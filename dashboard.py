from pathlib import Path
import zipfile, json
import pandas as pd
import numpy as np
import streamlit as st
import plotly.express as px

ROOT = Path(__file__).resolve().parent
ZIP_PATH = ROOT / "data" / "zippto_night_owl_v1.1.zip"
CITY_MAP = {"mumbai":"Mumbai","bombay":"Mumbai","bengaluru":"Bengaluru","bangalore":"Bengaluru","blr":"Bengaluru",
            "gurugram":"Gurugram","gurgaon":"Gurugram","hyderabad":"Hyderabad","hyd":"Hyderabad"}

@st.cache_data
def load_data():
    with zipfile.ZipFile(ZIP_PATH) as z:
        raw = pd.read_csv(z.open("orders.csv"))
        stores = pd.read_csv(z.open("stores.csv"))
        assign = pd.read_csv(z.open("experiment_assignment.csv"))
        rider = pd.read_csv(z.open("cost_rider_by_hour.csv"))
        cost = json.loads(z.read("cost_sheet.json"))
    raw["is_utc"] = raw.created_at.str.endswith("Z", na=False)
    raw["created_ist"] = pd.to_datetime(raw.created_at.str.replace("Z","",regex=False), errors="coerce")
    raw.loc[raw.is_utc, "created_ist"] += pd.Timedelta(hours=5, minutes=30)
    raw["city_clean"] = raw.city.str.strip().str.lower().map(CITY_MAP)
    raw = raw.sort_values(["order_id","source_system"],
        key=lambda s: s.map({"app":0,"legacy_pos":1}) if s.name=="source_system" else s)
    raw = raw.drop_duplicates("order_id", keep="first")
    raw = raw.loc[~raw.is_test & raw.status.eq("DELIVERED")].copy()
    # Refund rows are stored separately with -R suffix.
    with zipfile.ZipFile(ZIP_PATH) as z:
        all_rows = pd.read_csv(z.open("orders.csv"))
    all_rows = all_rows.sort_values(["order_id","source_system"],
        key=lambda s: s.map({"app":0,"legacy_pos":1}) if s.name=="source_system" else s).drop_duplicates("order_id")
    all_rows = all_rows.loc[~all_rows.is_test & all_rows.status.eq("REFUNDED")].copy()
    all_rows["parent_order_id"] = all_rows.order_id.str.replace(r"-R$","",regex=True)
    refund = all_rows.groupby("parent_order_id").gmv.sum()
    raw = raw.merge(refund.rename("refund_gmv"), left_on="order_id", right_index=True, how="left")
    raw["refund_gmv"] = raw.refund_gmv.fillna(0)
    raw["net_gmv"] = raw.gmv + raw.refund_gmv
    raw["hour"] = raw.created_ist.dt.hour
    raw["hour_band"] = np.where(raw.hour.between(0,3),"night","day")
    raw["week"] = (raw.created_ist.dt.normalize() - pd.to_timedelta(raw.created_ist.dt.weekday, unit="D")).dt.strftime("%Y-%m-%d")
    raw["rider_cost"] = raw.hour.map(rider.set_index("hour").rider_cost_per_order)
    raw["net_revenue"] = cost["gross_margin_on_goods"] * (raw.gmv - raw.discount) + raw.delivery_fee
    raw["packaging_cost"] = cost["packaging_cost_per_order"]
    raw["pre_store_cm"] = raw.net_revenue - raw.rider_cost - raw.packaging_cost
    raw = raw.loc[raw.created_ist >= pd.Timestamp("2026-09-28")].copy()
    raw = raw.merge(assign[["customer_id","experiment_group"]], on="customer_id", how="left")
    return raw, stores, cost

st.set_page_config(page_title="Zippto Night Owl", layout="wide")
st.title("Zippto Night Owl — Night Delivery Economics")
st.caption("Cleaned, delivered orders | IST | 28 Sep–22 Nov 2026")

df, stores, cost = load_data()
cities = ["All"] + sorted(df.city_clean.dropna().unique().tolist())
weeks = ["All"] + sorted(df.week.unique().tolist())
groups = ["All"] + sorted(df.experiment_group.dropna().unique().tolist())
bands = ["All", "day", "night"]

c1,c2,c3,c4 = st.columns(4)
city_sel = c1.selectbox("City", cities)
band_sel = c2.selectbox("Hour band", bands)
week_sel = c3.selectbox("Week starting (IST)", weeks)
group_sel = c4.selectbox("Experiment group", groups)

base = df.copy()
if city_sel != "All": base = base[base.city_clean.eq(city_sel)]
if week_sel != "All": base = base[base.week.eq(week_sel)]
if band_sel != "All": base = base[base.hour_band.eq(band_sel)]
# Compute shared store-cost allocation using all experiment groups before applying the group filter.
night_base = base[base.hour_band.eq("night")]
date_count = night_base.created_ist.dt.date.nunique()
city_store_cost = stores[stores.night_enabled].groupby("city").size() * date_count * cost["night_store_cost_per_store_per_night_inr"]
night_counts = night_base.groupby("city_clean").size()
per_order_store = (city_store_cost / night_counts).replace([np.inf,-np.inf],np.nan).fillna(0)
base["allocated_store_cost"] = np.where(base.hour_band.eq("night"), base.city_clean.map(per_order_store).fillna(0), 0)
base["contribution"] = base.pre_store_cm - base.allocated_store_cost
filtered = base.copy()
if group_sel != "All": filtered = filtered[filtered.experiment_group.eq(group_sel)]

n = len(filtered)
gmv = filtered.gmv.sum()
aov = filtered.gmv.mean() if n else 0
cm = filtered.contribution.mean() if n else 0
ontime = (filtered.delivered_minutes <= filtered.promised_minutes).mean() if n else 0
night_customers = filtered.loc[filtered.hour_band.eq("night")].groupby("customer_id").size()
repeat = (night_customers.ge(2).mean() if len(night_customers) else np.nan)

k1,k2,k3,k4,k5,k6 = st.columns(6)
k1.metric("Delivered orders", f"{n:,}")
k2.metric("GMV", f"₹{gmv:,.0f}")
k3.metric("AOV", f"₹{aov:,.2f}")
k4.metric("CM / order", f"₹{cm:,.2f}")
k5.metric("On-time", f"{ontime:.1%}")
k6.metric("Night repeat", "—" if pd.isna(repeat) else f"{repeat:.1%}")

st.divider()
left,right = st.columns(2)
with left:
    weekly = filtered.groupby(["week","hour_band"]).agg(orders=("order_id","size"), gmv=("gmv","sum")).reset_index()
    st.subheader("Orders by week and hour band")
    if len(weekly):
        st.plotly_chart(px.bar(weekly, x="week", y="orders", color="hour_band", barmode="group"), use_container_width=True)
with right:
    city = filtered.groupby("city_clean").agg(orders=("order_id","size"), cm_per_order=("contribution","mean")).reset_index()
    st.subheader("City contribution per order")
    if len(city):
        st.plotly_chart(px.bar(city, x="city_clean", y="cm_per_order", color="city_clean"), use_container_width=True)

st.subheader("Hour-of-day profile")
hour = filtered.groupby("hour").agg(orders=("order_id","size"), aov=("gmv","mean"), cm_per_order=("contribution","mean")).reset_index()
if len(hour):
    st.plotly_chart(px.line(hour, x="hour", y="orders", markers=True), use_container_width=True)

st.subheader("Order drill-down")
cols = ["order_id","created_ist","city_clean","customer_id","experiment_group","hour_band","gmv","discount","delivery_fee","refund_gmv","delivered_minutes","promised_minutes","contribution"]
st.dataframe(filtered[cols].sort_values("created_ist", ascending=False), use_container_width=True, hide_index=True)

st.caption("Contribution follows the supplied cost sheet: 22% × (GMV − discount) + delivery fee − rider − packaging − allocated night store cost. Shared store cost is allocated across all night orders in the selected city/week scope before experiment-group filtering.")
