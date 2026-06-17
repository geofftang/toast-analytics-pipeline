#!/usr/bin/env python3
"""
Fetch Toast SFTP exports and upload to S3.
Downloads all 7 CSV files to preserve data within 7-day retention window.

Strategy:
- Days 1-3: Force re-pull (catches voids, refunds, tip adjustments)
- Days 4-7: Skip if already in S3 (idempotent)

Configuration is loaded from S3 secrets to enable adding restaurants without code changes.
"""

import os
import sys
import json
import paramiko
import boto3
import pandas as pd
from io import BytesIO, StringIO
from datetime import datetime, timedelta
from pathlib import Path
from tempfile import NamedTemporaryFile

# Toast file mappings
TOAST_FILES = {
    'orders': {
        'filename': 'OrderDetails.csv',
        'schema': 'toast_orders_v1.json'
    },
    'checks': {
        'filename': 'CheckDetails.csv',
        'schema': 'toast_checks_v1.json'
    },
    'items': {
        'filename': 'ItemSelectionDetails.csv',
        'schema': 'toast_items_v1.json'
    },
    'modifiers': {
        'filename': 'ModifiersSelectionDetails.csv',
        'schema': 'toast_modifiers_v1.json'
    },
    'payments': {
        'filename': 'PaymentDetails.csv',
        'schema': 'toast_payments_v1.json'
    },
    'timeentries': {
        'filename': 'TimeEntries.csv',
        'schema': 'toast_timeentries_v1.json'
    },
    'allitems': {
        'filename': 'AllItemsReport.csv',
        'schema': 'toast_allitems_v1.json'
    }
}


def load_restaurant_config(s3_client, bucket):
    """Load restaurant configuration from S3 secrets"""
    try:
        response = s3_client.get_object(
            Bucket=bucket,
            Key='secrets/config/restaurants.json'
        )
        return json.loads(response['Body'].read())
    except Exception as e:
        print(f"❌ Failed to load restaurant config from S3: {e}")
        print("   Make sure secrets/config/restaurants.json exists in S3")
        sys.exit(1)


def download_sftp_key(s3_client, bucket, key_path):
    """Download SFTP private key from S3 to temporary file"""
    try:
        response = s3_client.get_object(
            Bucket=bucket,
            Key=key_path
        )
        
        # Write to temporary file with secure permissions
        temp_key = NamedTemporaryFile(mode='wb', delete=False, suffix='.pem')
        temp_key.write(response['Body'].read())
        temp_key.close()
        
        # Set restrictive permissions (required by SSH)
        os.chmod(temp_key.name, 0o600)
        
        return temp_key.name
    except Exception as e:
        print(f"❌ Failed to download SFTP key from S3: {e}")
        sys.exit(1)


def discover_locations(sftp):
    """Auto-discover all locations from SFTP root directory"""
    try:
        all_dirs = sftp.listdir('/')
        
        # Filter to valid export IDs (numeric or starts with 'pw')
        locations = {}
        for dir_name in all_dirs:
            # Keep numeric IDs and 'pw' prefixed IDs
            if dir_name.isdigit() or (isinstance(dir_name, str) and dir_name.startswith('pw')):
                locations[dir_name] = dir_name  # Use export_id as slug initially
        
        return locations
    except Exception as e:
        print(f"⚠️  Error discovering locations: {e}")
        return {}


def load_schema(schema_file):
    """Load expected schema from JSON file"""
    schema_path = Path(__file__).parent.parent / 'schemas' / schema_file
    with open(schema_path) as f:
        return json.load(f)


def validate_schema(df, schema, table_name):
    """
    Validate CSV against expected schema.
    CRASH on missing required columns.
    WARN on new columns (don't crash - Toast adding fields is safe).
    """
    expected_cols = set(schema['required_columns'].keys())
    actual_cols = set(df.columns)
    
    missing = expected_cols - actual_cols
    new = actual_cols - expected_cols
    
    if missing:
        raise ValueError(
            f"SCHEMA ERROR in {table_name}: Missing required columns {missing}\n"
            f"Toast may have changed export format. Check with Toast support.\n"
            f"Update schema file or fix column mapping."
        )
    
    if new:
        print(f"⚠️  WARNING: New columns in {table_name}: {new}")
        print(f"   Pipeline continuing. Update schema at your convenience.")
    
    return True


def check_already_processed(s3_client, bucket, key):
    """Check if this file already exists in S3 (idempotency)"""
    try:
        s3_client.head_object(Bucket=bucket, Key=key)
        return True
    except s3_client.exceptions.ClientError:
        return False


def main():
    # Configuration from environment
    restaurant_id = os.environ.get('RESTAURANT_ID')
    if not restaurant_id:
        print("❌ ERROR: RESTAURANT_ID environment variable is required")
        print("   Usage: RESTAURANT_ID=<id> python scripts/fetch_toast_sftp.py")
        print("   Available options: defined in secrets/restaurants.json")
        sys.exit(1)

    # Date handling:
    # - If PROCESS_DATE is set: process only that date (for manual backfills)
    # - Otherwise: process last 7 days (Toast retention window)
    #   - Days 1-3: force re-pull (catches voids/refunds/tip adjustments)
    #   - Days 4-7: skip if already in S3
    single_date = os.environ.get('PROCESS_DATE')
    s3_bucket = os.environ.get('S3_BUCKET')
    if not s3_bucket:
        print("❌ ERROR: S3_BUCKET environment variable is required")
        sys.exit(1)
    
    if single_date:
        # Single date mode - for manual backfills
        dates_to_process = [(single_date, True)]  # (date, force_repull)
        print(f"Processing single date: {single_date}")
    else:
        # Default: last 7 days
        # Days 1-3: force re-pull (corrections window)
        # Days 4-7: skip if exists
        dates_to_process = []
        for days_ago in range(1, 8):  # 1-7 days ago
            date_str = (datetime.now() - timedelta(days=days_ago)).strftime('%Y%m%d')
            force_repull = days_ago <= 3  # Force re-pull for last 3 days
            dates_to_process.append((date_str, force_repull))
        print(f"Processing last 7 days (force re-pull on days 1-3)")
    
    # Initialize S3
    s3 = boto3.client('s3')
    
    # Load restaurant configuration from S3
    print(f"Loading configuration for restaurant: {restaurant_id}...")
    all_configs = load_restaurant_config(s3, s3_bucket)
    
    if restaurant_id not in all_configs:
        print(f"❌ Restaurant '{restaurant_id}' not found in configuration")
        print(f"   Available restaurants: {list(all_configs.keys())}")
        sys.exit(1)
    
    restaurant_config = all_configs[restaurant_id]
    print(f"✓ Loaded config for {restaurant_id}")
    
    # Download SFTP key from S3
    sftp_key_path = download_sftp_key(s3, s3_bucket, f"secrets/{restaurant_config['sftp_key']}")
    
    # Connect to SFTP
    sftp_host = restaurant_config['sftp_host']
    sftp_user = restaurant_config['sftp_user']
    print(f"Connecting to Toast SFTP ({sftp_host})...")
    ssh = paramiko.SSHClient()
    ssh.load_system_host_keys()
    # RejectPolicy is the secure default; add the Toast host fingerprint to known_hosts before first run
    ssh.set_missing_host_key_policy(paramiko.RejectPolicy())
    ssh.connect(
        sftp_host,
        username=sftp_user,
        key_filename=sftp_key_path
    )
    sftp = ssh.open_sftp()
    print("✓ Connected to SFTP")
    
    # Auto-discover locations from SFTP
    print(f"Discovering locations for {restaurant_id}...")
    locations = discover_locations(sftp)
    print(f"✓ Found {len(locations)} locations: {list(locations.keys())}")
    
    # Process each date and location
    failed_locations = []
    
    for process_date, force_repull in dates_to_process:
        print(f"\n{'#'*60}")
        print(f"# DATE: {process_date} {'(FORCE RE-PULL)' if force_repull else '(skip if exists)'}")
        print(f"{'#'*60}")
        
        for export_id, location_slug in locations.items():
            print(f"\n  Location: {location_slug} (export_id={export_id})")
            
            # Process each file type
            for table_name, file_info in TOAST_FILES.items():
                try:
                    sftp_path = f"{export_id}/{process_date}/{file_info['filename']}"
                    s3_key = f"raw/toast/{table_name}/restaurant_id={restaurant_id}/location={location_slug}/date={process_date}/{table_name}.parquet"
                    
                    # Check if already processed (skip unless force_repull)
                    if not force_repull and check_already_processed(s3, s3_bucket, s3_key):
                        print(f"    ⏭  {table_name}: Already in S3, skipping")
                        continue
                    
                    if force_repull:
                        print(f"    📥 {table_name}: Fetching (force re-pull)...")
                    else:
                        print(f"    📥 {table_name}: Fetching...")
                    
                    # Download CSV
                    with sftp.open(sftp_path) as f:
                        csv_data = f.read().decode('utf-8')
                    
                    # Parse CSV - let pandas infer types naturally
                    # union_by_name in DuckDB handles schema mismatches across files
                    df = pd.read_csv(StringIO(csv_data), low_memory=False)
                    
                    # Add metadata columns
                    df['restaurant_id'] = restaurant_id
                    df['_location_slug'] = location_slug
                    df['_export_id'] = export_id
                    df['_ingestion_timestamp'] = datetime.utcnow()
                    
                    # Validate schema
                    schema = load_schema(file_info['schema'])
                    validate_schema(df, schema, table_name)
                    
                    # Convert to Parquet
                    parquet_buffer = BytesIO()
                    df.to_parquet(
                        parquet_buffer,
                        index=False,
                        compression='snappy',
                        engine='pyarrow'
                    )
                    
                    # Upload to S3
                    parquet_buffer.seek(0)
                    s3.put_object(
                        Bucket=s3_bucket,
                        Key=s3_key,
                        Body=parquet_buffer
                    )
                    
                    print(f"    ✓ {table_name}: Uploaded ({len(df)} rows)")
                    
                except FileNotFoundError:
                    print(f"    ⚠️  {table_name}: Not found on SFTP")
                except Exception as e:
                    print(f"    ❌ {table_name}: ERROR - {str(e)}")
                    failed_locations.append(f"{location_slug}/{table_name}/{process_date}")
    
    # Cleanup
    sftp.close()
    ssh.close()
    
    # Remove temporary key file
    try:
        os.unlink(sftp_key_path)
    except:
        pass
    
    # Report results
    print(f"\n{'='*60}")
    if failed_locations:
        print(f"❌ Pipeline completed with errors:")
        for loc in failed_locations:
            print(f"   - {loc}")
        sys.exit(1)
    else:
        print(f"✅ All locations processed successfully!")
        sys.exit(0)


if __name__ == '__main__':
    main()
