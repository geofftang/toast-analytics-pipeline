#!/usr/bin/env python3
"""
Synthetic Toast POS data generator for restaurant-analytics dev environment.

Customer-centric: builds a seeded customer population per restaurant, then emits
each customer's order history over a ~10-month window plus anonymous walk-in fill.
First-order attributes (channel / daypart / beverage) are drawn CONDITIONED on the
customer's eventual loyalty, so they genuinely predict retention in the output.
The effect sizes are tuned to realistic restaurant retention benchmarks (online-first
customers retain better, an early second visit signals higher lifetime value); the
data is fully synthetic — no real customer or client records are used.

Determinism: the customer population and all behaviour are seed-reproducible
(SEED). The calendar is anchored to the run date (END_DATE = yesterday) so the
demo always shows current data on clone — and because churn_status is computed
vs CURRENT_DATE in dim_customers, the data must end near "now" to produce a
realistic Active/At-Risk/Critical/Lost spread rather than all-Lost.

Tables: orders, checks, payments, items, timeentries  (5 of 7 Toast exports;
modifiers + allitems have no mart consumers and are omitted).

Writes to: ./data/raw/toast/<table>/restaurant_id=<id>/date=<ym>/part-0.parquet
Run from repo root: python3 scripts/generate_synthetic_data.py
"""

import random
import uuid
from pathlib import Path
from datetime import datetime, timedelta

import pandas as pd
import pyarrow as pa
import pyarrow.parquet as pq
from faker import Faker

SEED = 42
random.seed(SEED)
fake = Faker()
Faker.seed(SEED)

# Calendar anchored to run date: window ends yesterday, spans ~10 months back.
END_DATE    = datetime.combine((datetime.now() - timedelta(days=1)).date(), datetime.min.time())
START_DATE  = END_DATE - timedelta(days=300)
WINDOW_DAYS = (END_DATE - START_DATE).days
OUTPUT_ROOT = Path("data/raw/toast")
EXPORT_ID   = "synthetic-v2"
INGESTED_AT = END_DATE + timedelta(days=1)

# ── Customer population sizing ────────────────────────────────────────────────
CUSTOMERS_PER_RESTAURANT = 3200   # trackable, identified customers
ANON_ORDERS_PER_DAY      = (12, 26)  # walk-ins with no customer identity, per location-day

# ── Segment mix + order-day ranges (tuned to realistic restaurant benchmarks) ─
# segment, share, (min_order_days, max_order_days)
SEGMENTS = [
    ("New",     0.551, (1, 1)),
    ("Casual",  0.260, (2, 4)),
    ("Regular", 0.068, (5, 7)),
    ("Loyal",   0.121, (8, 38)),
]

# First-order channel conditioned on segment → reproduces Online 48% vs POS 29% return.
# P(Online | New) = 0.766, P(Online | repeat) = 0.854  → Online ~48% / POS ~29% return.
P_ONLINE_NEW    = 0.766
P_ONLINE_REPEAT = 0.854

# First-order daypart conditioned on segment → Breakfast 47% > Lunch 44% > Afternoon 37%.
# (daypart, p_new, p_repeat)
DAYPART_COND = [
    ("Breakfast", 0.34, 0.39),
    ("Lunch",     0.60, 0.59),
    ("Afternoon", 0.06, 0.02),
]
DAYPART_HOURS = {"Breakfast": (7, 10), "Lunch": (11, 14), "Afternoon": (15, 21)}

# First-order beverage conditioned on segment → mild lift (+~2pts return).
P_BEV_NEW    = 0.115
P_BEV_REPEAT = 0.130

# Churn bucket among REPEAT customers → Active 40 / At Risk 16 / Critical 10 / Lost 34.
# Determines each customer's last_order_date relative to END_DATE (≈ "now").
CHURN_BUCKETS = [
    ("Active",   0.40, (1, 30)),
    ("AtRisk",   0.16, (31, 60)),
    ("Critical", 0.10, (61, 90)),
    ("Lost",     0.34, (91, WINDOW_DAYS - 30)),
]

# P(second order within 14 days) by segment → reproduces within-14d ≈ 1.9x LTV.
# Kept relatively flat so within-14d isn't dominated by the highest-LTV (Loyal) tail.
P_FAST_SECOND = {"Casual": 0.40, "Regular": 0.47, "Loyal": 0.54}

RESTAURANTS = [
    {
        "id": "burger-barn",
        "locations": [
            {"slug": "downtown", "id": "1001", "name": "Downtown"},
            {"slug": "eastside", "id": "1002", "name": "Eastside"},
            {"slug": "midtown",  "id": "1003", "name": "Midtown"},
        ],
    },
    {
        "id": "metro-diner",
        "locations": [
            {"slug": "main-st", "id": "2001", "name": "Main Street"},
            {"slug": "north",   "id": "2002", "name": "North"},
            {"slug": "harbor",  "id": "2003", "name": "Harbor"},
        ],
    },
]

MENUS = {
    "burger-barn": [
        {"menu": "Main", "menu_group": "Burgers",  "menu_item": "Classic Burger",    "sales_category": "Food",      "price": 9.99,  "weight": 20},
        {"menu": "Main", "menu_group": "Burgers",  "menu_item": "Cheeseburger",       "sales_category": "Food",      "price": 10.99, "weight": 25},
        {"menu": "Main", "menu_group": "Burgers",  "menu_item": "BBQ Bacon Burger",   "sales_category": "Food",      "price": 12.99, "weight": 15},
        {"menu": "Main", "menu_group": "Burgers",  "menu_item": "Veggie Burger",      "sales_category": "Food",      "price": 10.49, "weight": 8},
        {"menu": "Main", "menu_group": "Sides",    "menu_item": "Fries",              "sales_category": "Food",      "price": 3.99,  "weight": 30},
        {"menu": "Main", "menu_group": "Sides",    "menu_item": "Onion Rings",        "sales_category": "Food",      "price": 4.49,  "weight": 10},
        {"menu": "Main", "menu_group": "Drinks",   "menu_item": "Soda",               "sales_category": "Beverages", "price": 2.99,  "weight": 20},
        {"menu": "Main", "menu_group": "Drinks",   "menu_item": "Milkshake",          "sales_category": "Beverages", "price": 5.99,  "weight": 8},
        {"menu": "Main", "menu_group": "Salads",   "menu_item": "Side Salad",         "sales_category": "Food",      "price": 4.99,  "weight": 6},
        {"menu": "Main", "menu_group": "Chicken",  "menu_item": "Chicken Sandwich",   "sales_category": "Food",      "price": 11.49, "weight": 18},
    ],
    "metro-diner": [
        {"menu": "Breakfast", "menu_group": "Eggs",       "menu_item": "Eggs Benedict",       "sales_category": "Food",      "price": 13.99, "weight": 15},
        {"menu": "Breakfast", "menu_group": "Eggs",       "menu_item": "Classic Omelette",    "sales_category": "Food",      "price": 11.99, "weight": 18},
        {"menu": "Breakfast", "menu_group": "Pancakes",   "menu_item": "Buttermilk Pancakes", "sales_category": "Food",      "price": 9.99,  "weight": 20},
        {"menu": "Breakfast", "menu_group": "Toast",      "menu_item": "French Toast",        "sales_category": "Food",      "price": 10.49, "weight": 12},
        {"menu": "Lunch",     "menu_group": "Sandwiches", "menu_item": "Club Sandwich",       "sales_category": "Food",      "price": 13.49, "weight": 18},
        {"menu": "Lunch",     "menu_group": "Sandwiches", "menu_item": "BLT",                 "sales_category": "Food",      "price": 11.99, "weight": 14},
        {"menu": "Lunch",     "menu_group": "Salads",     "menu_item": "Cobb Salad",          "sales_category": "Food",      "price": 12.49, "weight": 10},
        {"menu": "Drinks",    "menu_group": "Hot",        "menu_item": "Coffee",              "sales_category": "Beverages", "price": 3.49,  "weight": 25},
        {"menu": "Drinks",    "menu_group": "Juices",     "menu_item": "Orange Juice",        "sales_category": "Beverages", "price": 3.99,  "weight": 15},
    ],
}

EMPLOYEES = {
    "burger-barn": [
        ("E101", "Alice Nguyen",   "Server",   12.50),
        ("E102", "Bob Kim",        "Server",   12.50),
        ("E103", "Carlos Reyes",   "Server",   12.50),
        ("E104", "Diana Park",     "Cook",     14.00),
        ("E105", "Ethan Brooks",   "Cook",     14.00),
        ("E106", "Fiona Walsh",    "Manager",  18.00),
    ],
    "metro-diner": [
        ("E201", "George Chen",    "Server",   12.50),
        ("E202", "Hannah Li",      "Server",   12.50),
        ("E203", "Ivan Petrov",    "Server",   12.50),
        ("E204", "Julia Santos",   "Cook",     14.00),
        ("E205", "Kevin Moore",    "Cook",     14.00),
        ("E206", "Laura Beck",     "Manager",  18.00),
    ],
}

PAYMENT_TYPES = ["Credit"] * 6 + ["Cash"] * 2 + ["Gift Card", "Other"]
SERVERS       = ["Alice", "Bob", "Carlos", "Diana", "Elena"]
TABLES        = ["1", "2", "3", "4", "5", "Bar", "Patio-1"]
DINING_AREAS  = ["Main Floor", "Patio", "Bar"]
SERVICES      = ["Full Service", "Counter Service"]
DINING_OPTIONS = ["Dine In", "Take Out", "Delivery"]
NON_FIRST_SOURCES = ["In Store"] * 5 + ["Branded Online Ordering"] * 4 + ["API"]


def _fmt(dt: datetime) -> str:
    return dt.strftime("%-m/%-d/%y %-I:%M %p")

def _fmt4(dt: datetime) -> str:
    return dt.strftime("%-m/%-d/%Y %-I:%M %p")


def _weighted_choice(pairs):
    """pairs = [(value, weight), ...] → one value."""
    vals    = [p[0] for p in pairs]
    weights = [p[1] for p in pairs]
    return random.choices(vals, weights=weights, k=1)[0]


def _build_customer(restaurant_id: str) -> dict:
    """One seeded customer: identity + segment + first-order attributes + order schedule."""
    segment = _weighted_choice([(s[0], s[1]) for s in SEGMENTS])
    lo, hi  = next(s[2] for s in SEGMENTS if s[0] == segment)
    order_days = random.randint(lo, hi)
    is_repeat  = segment != "New"

    # First-order attributes conditioned on loyalty (this is what makes them predictive).
    p_online = P_ONLINE_REPEAT if is_repeat else P_ONLINE_NEW
    channel  = "Branded Online Ordering" if random.random() < p_online else "In Store"

    dp_key   = "p_repeat" if is_repeat else "p_new"
    idx      = 2 if is_repeat else 1
    daypart  = _weighted_choice([(d[0], d[idx]) for d in DAYPART_COND])

    p_bev      = P_BEV_REPEAT if is_repeat else P_BEV_NEW
    had_bev    = random.random() < p_bev

    # Schedule: last order date from churn bucket (relative to END_DATE ≈ now).
    if is_repeat:
        cb = _weighted_choice([(c[0], c[1]) for c in CHURN_BUCKETS])
        cb_lo, cb_hi = next(c[2] for c in CHURN_BUCKETS if c[0] == cb)
    else:
        # New customers: single order spread across the whole window.
        cb_lo, cb_hi = 1, WINDOW_DAYS - 1
    last_off = random.randint(cb_lo, cb_hi)              # days before END_DATE
    last_order = END_DATE - timedelta(days=last_off)

    # Build order-day offsets (days from START_DATE), scaled to fit the window so
    # high-frequency customers keep all their visits (no truncation).
    last_pos = WINDOW_DAYS - last_off                    # offset of last order from START_DATE
    dates = [last_order]
    if order_days > 1 and last_pos > 1:
        # Typical inter-visit gap by segment — Loyal order frequently (short gaps).
        typ_gap = {"Casual": 30, "Regular": 18, "Loyal": 11}.get(segment, 20)
        tenure  = min(last_pos, int((order_days - 1) * typ_gap * random.uniform(0.7, 1.3)))
        tenure  = max(tenure, order_days - 1)            # need room for distinct days
        first_pos = last_pos - tenure
        # First→second gap controls the 14-day-window metric.
        if random.random() < P_FAST_SECOND.get(segment, 0.3):
            second_pos = first_pos + random.randint(2, min(14, tenure - 1))
        else:
            second_pos = first_pos + random.randint(min(15, tenure - 1), tenure - 1)
        fixed = {first_pos, second_pos, last_pos}
        # Fill the remaining visits with distinct offsets between first and last.
        pool = [p for p in range(first_pos + 1, last_pos) if p not in fixed]
        random.shuffle(pool)
        extra = pool[:max(0, order_days - len(fixed))]
        offs = sorted(fixed.union(extra))
        dates = [START_DATE + timedelta(days=p) for p in offs]

    return {
        "customer_id": str(uuid.uuid4()),
        "name":  fake.name(),
        "phone": fake.phone_number(),
        "email": fake.email(),
        "segment": segment,
        "first_channel": channel,
        "first_daypart": daypart,
        "first_had_beverage": had_bev,
        "order_dates": dates,
    }


def _order_datetime(date: datetime, daypart: str | None) -> datetime:
    if daypart:
        lo, hi = DAYPART_HOURS[daypart]
        hour = random.randint(lo, hi)
    else:
        hour = random.randint(7, 21)
    return date + timedelta(hours=hour, minutes=random.randint(0, 59))


def _emit_order(buckets, restaurant_id, location, when, order_num, customer,
                force_channel=None, first_had_beverage=None):
    """Append one fully-consistent order across orders/checks/payments/items."""
    menu_items = MENUS[restaurant_id]
    item_weights = [m["weight"] for m in menu_items]
    beverages = [m for m in menu_items if m["sales_category"] == "Beverages"]
    non_bev   = [m for m in menu_items if m["sales_category"] != "Beverages"]

    order_id = str(uuid.uuid4())
    check_id = str(uuid.uuid4())
    pay_id   = str(uuid.uuid4())

    opened = when
    dur    = random.randint(5, 90)
    paid   = opened + timedelta(minutes=dur)
    closed = paid   + timedelta(minutes=2)

    guests   = random.randint(1, 6)
    order_src = force_channel if force_channel else random.choice(NON_FIRST_SOURCES)
    server   = random.choice(SERVERS)
    table    = random.choice(TABLES)
    pay_type = random.choice(PAYMENT_TYPES)

    has_cust = customer is not None
    cust_id  = customer["customer_id"] if has_cust else None

    # Item selection. On a customer's first order, force beverage presence/absence
    # to match the customer's first_had_beverage flag so the mart's derivation is true.
    n_items = random.randint(1, 3)
    if first_had_beverage is True:
        chosen = [random.choice(beverages)] + random.choices(non_bev, weights=[m["weight"] for m in non_bev], k=max(0, n_items - 1))
    elif first_had_beverage is False:
        chosen = random.choices(non_bev, weights=[m["weight"] for m in non_bev], k=n_items)
    else:
        chosen = random.choices(menu_items, weights=item_weights, k=n_items)

    meta = dict(
        restaurant_id=restaurant_id,
        _location_slug=location["slug"],
        _export_id=EXPORT_ID,
        _ingestion_timestamp=INGESTED_AT,
    )

    order_subtotal = 0.0
    for item_def in chosen:
        qty        = random.choices([1, 2, 3], weights=[80, 16, 4], k=1)[0]
        unit_price = item_def["price"]
        gross      = round(unit_price * qty, 2)
        net        = gross
        item_tax   = round(net * 0.0875, 2)
        order_subtotal += net

        buckets["items"].append({
            **meta,
            "Order Id":         order_id,
            "Order #":          order_num,
            "Check Id":         check_id,
            "Item Selection Id": str(uuid.uuid4()),
            "Item Id":          item_def["menu_item"].replace(" ", "_").upper()[:20],
            "Master Id":        item_def["menu_item"].replace(" ", "_").upper()[:20],
            "Location":         location["id"],
            "Server":           server,
            "Table":            table,
            "Dining Area":      random.choice(DINING_AREAS),
            "Service":          random.choice(SERVICES),
            "Dining Option":    random.choice(DINING_OPTIONS),
            "Tab Name":         None,
            "Sent Date":        _fmt(opened + timedelta(minutes=2)),
            "Order Date":       _fmt(opened),
            "SKU":              None,
            "PLU":              None,
            "Menu Item":        item_def["menu_item"],
            "Menu Subgroup(s)": None,
            "Menu Group":       item_def["menu_group"],
            "Menu":             item_def["menu"],
            "Sales Category":   item_def["sales_category"],
            "Gross Price":      gross,
            "Discount":         0.0,
            "Net Price":        net,
            "Qty":              float(qty),
            "Tax":              item_tax,
            "Void?":            False,
            "Deferred":         False,
            "Tax Exempt":       False,
            "Tax Inclusion Option": "Add",
            "Dining Option Tax": None,
        })

    tax   = round(order_subtotal * 0.0875, 2)
    tip   = round(order_subtotal * random.uniform(0.15, 0.22), 2) if order_src != "API" else 0.0
    total = round(order_subtotal + tax + tip, 2)

    buckets["orders"].append({
        **meta,
        "Order Id":                  order_id,
        "Order #":                   order_num,
        "Location":                  location["id"],
        "Opened":                    _fmt(opened),
        "Paid":                      _fmt(paid),
        "Closed":                    _fmt(closed),
        "Checks":                    str(order_num),
        "# of Guests":               guests,
        "Tab Names":                 None,
        "Server":                    server,
        "Table":                     table,
        "Revenue Center":            "Main",
        "Dining Area":               random.choice(DINING_AREAS),
        "Service":                   random.choice(SERVICES),
        "Dining Options":            random.choice(DINING_OPTIONS),
        "Order Source":              order_src,
        "Duration (Opened to Paid)": f"{dur}m",
        "Discount Amount":           0.0,
        "Amount":                    order_subtotal,
        "Tax":                       tax,
        "Tip":                       tip,
        "Gratuity":                  0.0,
        "Total":                     total,
        "Voided":                    False,
    })

    buckets["checks"].append({
        **meta,
        "Check Id":           check_id,
        "Check #":            order_num,
        "Customer Id":        cust_id,
        "Location Code":      location["id"],
        "Customer":           customer["name"]  if has_cust else None,
        "Customer Phone":     customer["phone"] if has_cust else None,
        "Customer Email":     customer["email"] if has_cust else None,
        "Customer Family":    None,
        "Opened Date":        opened.strftime("%Y-%m-%d"),
        "Opened Time":        opened.strftime("%H:%M"),
        "Item Description":   "Various items",
        "Server":             server,
        "Tender":             pay_type,
        "Table Size":         guests,
        "Link":               None,
        "Tax":                tax,
        "Total":              total,
        "Discount":           0.0,
        "Reason of Discount": None,
    })

    buckets["payments"].append({
        **meta,
        "Payment Id":               pay_id,
        "Order Id":                 order_id,
        "Order #":                  order_num,
        "Check Id":                 check_id,
        "Check #":                  order_num,
        "House Acct #":             None,
        "Location":                 location["id"],
        "Server":                   server,
        "Table":                    table,
        "Dining Area":              random.choice(DINING_AREAS),
        "Service":                  random.choice(SERVICES),
        "Dining Option":            random.choice(DINING_OPTIONS),
        "Tab Name":                 None,
        "Paid Date":                _fmt4(paid),
        "Order Date":               _fmt4(opened),
        "Refund Date":              None,
        "Void Date":                None,
        "Amount":                   order_subtotal,
        "Tip":                      tip,
        "Gratuity":                 0.0,
        "Total":                    total,
        "Swiped Card Amount":       order_subtotal if pay_type == "Credit" else None,
        "Keyed Card Amount":        None,
        "Amount Tendered":          total          if pay_type == "Cash"   else None,
        "Refund Amount":            None,
        "Refund Tip Amount":        None,
        "V/MC/D Fees":              None,
        "Status":                   "CAPTURED",
        "Type":                     pay_type,
        "Cash Drawer":              None,
        "Card Type":                "Visa" if pay_type == "Credit" else None,
        "Other Type":               None,
        "Last 4 Card Digits":       str(random.randint(1000, 9999)) if pay_type == "Credit"    else None,
        "Last 4 Gift Card Digits":  str(random.randint(1000, 9999)) if pay_type == "Gift Card" else None,
        "First 5 Gift Card Digits": str(random.randint(10000,99999)) if pay_type == "Gift Card" else None,
        "Refunded":                 None,
        "Void User":                None,
        "Void Approver":            None,
        "Email":                    None,
        "Phone":                    None,
        "Room Info":                None,
        "Receipt":                  None,
        "Source":                   None,
    })


def _day_timeentries(restaurant_id: str, location: dict, date: datetime) -> list:
    """Generate 4-8 shift records for one location-day."""
    employees = EMPLOYEES[restaurant_id]
    rows = []
    staff = random.sample(employees, k=random.randint(3, min(5, len(employees))))

    shift_windows = [(7, 5), (11, 6), (16, 5), (9, 8)]

    for emp_id, emp_name, job_title, wage in staff:
        start_h, dur_h = random.choice(shift_windows)
        start_m = random.randint(0, 30)
        clock_in  = date + timedelta(hours=start_h, minutes=start_m)
        clock_out = clock_in + timedelta(hours=dur_h, minutes=random.randint(-15, 15))

        total_h    = round((clock_out - clock_in).seconds / 3600, 2)
        break_h    = round(random.uniform(0, 0.5) if total_h > 5 else 0, 2)
        payable_h  = round(total_h - break_h, 2)
        regular_h  = round(min(payable_h, 8.0), 2)
        overtime_h = round(max(payable_h - 8.0, 0.0), 2)

        tips        = round(random.uniform(10, 80) if job_title == "Server" else 0, 2)
        regular_pay = round(regular_h * wage, 2)
        overtime_pay= round(overtime_h * wage * 1.5, 2)
        total_pay   = round(regular_pay + overtime_pay, 2)

        rows.append({
            "restaurant_id":       restaurant_id,
            "_location_slug":      location["slug"],
            "_export_id":          EXPORT_ID,
            "_ingestion_timestamp": INGESTED_AT,
            "Id":                  str(uuid.uuid4()),
            "GUID":                str(uuid.uuid4()),
            "Employee Id":         emp_id,
            "Employee GUID":       str(uuid.uuid4()),
            "Employee External Id": None,
            "Job Id":              f"J{emp_id}",
            "Job GUID":            str(uuid.uuid4()),
            "Job Code":            job_title[:4].upper(),
            "Location":            location["id"],
            "Location Code":       location["id"],
            "Employee":            emp_name,
            "Job Title":           job_title,
            "In Date":             _fmt(clock_in),
            "Out Date":            _fmt(clock_out),
            "Auto Clock-out":      "No",
            "Total Hours":         total_h,
            "Unpaid Break Time":   break_h,
            "Paid Break Time":     0.0,
            "Payable Hours":       payable_h,
            "Regular Hours":       regular_h,
            "Overtime Hours":      overtime_h,
            "Cash Tips Declared":  0.0,
            "Non Cash Tips":       tips,
            "Total Gratuity":      0.0,
            "Total Tips":          tips,
            "Tips Withheld":       0.0,
            "Wage":                wage,
            "Regular Pay":         regular_pay,
            "Overtime Pay":        overtime_pay,
            "Total Pay":           total_pay,
        })

    return rows


def _write(df: pd.DataFrame, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    pq.write_table(pa.Table.from_pandas(df, preserve_index=False), path)
    print(f"  {len(df):>7} rows → {path}")


def main() -> None:
    tables = ("orders", "checks", "payments", "items", "timeentries")

    for restaurant in RESTAURANTS:
        rid = restaurant["id"]
        locations = restaurant["locations"]
        buckets = {t: [] for t in tables}
        # Per (location-slug, date) order-number counter for Toast-style daily Order #.
        order_counter: dict[tuple, int] = {}

        def next_num(loc_slug, date):
            key = (loc_slug, date.strftime("%Y-%m-%d"))
            order_counter[key] = order_counter.get(key, 99) + 1
            return order_counter[key]

        # 1. Customer-attributed order history.
        for _ in range(CUSTOMERS_PER_RESTAURANT):
            cust = _build_customer(rid)
            if not cust["order_dates"]:
                continue
            home = random.choice(locations)
            for idx, d in enumerate(cust["order_dates"]):
                loc = home if random.random() < 0.9 else random.choice(locations)
                is_first = idx == 0
                daypart  = cust["first_daypart"] if is_first else None
                when = _order_datetime(d, daypart)
                _emit_order(
                    buckets, rid, loc, when, next_num(loc["slug"], d), cust,
                    force_channel=cust["first_channel"] if is_first else None,
                    first_had_beverage=cust["first_had_beverage"] if is_first else None,
                )

        # 2. Anonymous walk-in fill + 3. timeentries, per location-day.
        current = START_DATE
        while current <= END_DATE:
            for loc in locations:
                for _ in range(random.randint(*ANON_ORDERS_PER_DAY)):
                    when = _order_datetime(current, None)
                    _emit_order(buckets, rid, loc, when, next_num(loc["slug"], current), None)
                buckets["timeentries"].extend(_day_timeentries(rid, loc, current))
            current += timedelta(days=1)

        # 4. Write parquet per table for this restaurant.
        ym = START_DATE.strftime("%Y-%m")
        print(f"{rid}:")
        for table_name in tables:
            df = pd.DataFrame(buckets[table_name])
            _write(df, OUTPUT_ROOT / table_name / f"restaurant_id={rid}" / f"date={ym}" / "part-0.parquet")


if __name__ == "__main__":
    main()
