from pathlib import Path
import textwrap, zipfile, os, json

root = Path("/mnt/data/LIQUIDA")
for d in ["core", "database", "pages", "utils"]:
    (root / d).mkdir(parents=True, exist_ok=True)

files = {
"app.py": r'''
import streamlit as st
from database.connection import init_db
from core.calculations import get_dashboard_metrics

st.set_page_config(page_title="LÍQUIDA", page_icon="💰", layout="wide")
init_db()

st.title("💰 LÍQUIDA")
st.caption("Tu dinero, antes de gastarlo.")

m = get_dashboard_metrics()

c1, c2, c3, c4 = st.columns(4)
c1.metric("💵 Dinero disponible", f"S/ {m['cash']:,.2f}")
c2.metric("🧾 Obligaciones próximas", f"S/ {m['obligations']:,.2f}")
c3.metric("💰 Liquidez real", f"S/ {m['liquidity']:,.2f}")
c4.metric("🎯 Fondo para deseos", f"S/ {m['wish_capacity']:,.2f}")

st.divider()

status = m["status"]
if status == "🟢":
    st.success("🟢 SITUACIÓN SEGURA — Tus obligaciones próximas están cubiertas.")
elif status == "🟡":
    st.warning("🟡 PRECAUCIÓN — Puedes cubrir tus obligaciones, pero tu margen es reducido.")
else:
    st.error("🔴 ALERTA — Tu dinero actual no cubre todas las obligaciones y reservas previstas.")

left, right = st.columns(2)
with left:
    st.subheader("📅 Próximas obligaciones")
    if m["next_debts"]:
        for d in m["next_debts"]:
            st.write(f"**{d['due_date']}** · {d['description']} · **S/ {d['amount']:,.2f}**")
    else:
        st.info("No hay obligaciones registradas.")

with right:
    st.subheader("📊 Este mes")
    st.write(f"💳 Compras con tarjeta: **S/ {m['card_spend']:,.2f}**")
    st.write(f"📱 Yape: **S/ {m['yape_spend']:,.2f}**")
    st.write(f"💸 Otros movimientos: **S/ {m['other_spend']:,.2f}**")
    st.write(f"💰 Ahorro total: **S/ {m['savings']:,.2f}**")

st.divider()
st.subheader("🎯 ¿Me puedo permitir una compra?")
price = st.number_input("Precio de la compra", min_value=0.0, step=10.0)
if st.button("Analizar compra", type="primary"):
    if price <= m["wish_capacity"]:
        st.success(f"🟢 Sí. Según tus reglas actuales, tienes hasta S/ {m['wish_capacity']:,.2f} para deseos.")
    elif price <= m["card_wish_limit"] and m["card_wish_limit"] > 0:
        st.warning(f"🟡 Podría financiarse con tarjeta dentro de tu límite personal de S/ {m['card_wish_limit']:,.2f}, pero debes comprobar que podrás pagarla al vencimiento.")
    else:
        st.error(f"🔴 No es recomendable ahora. Tu capacidad actual para deseos es S/ {m['wish_capacity']:,.2f}.")
''',

"database/connection.py": r'''
import sqlite3
from pathlib import Path

DB_PATH = Path(__file__).resolve().parent / "liquida.db"

def get_conn():
    conn = sqlite3.connect(DB_PATH, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    return conn

def init_db():
    conn = get_conn()
    cur = conn.cursor()
    cur.executescript("""
    CREATE TABLE IF NOT EXISTS settings (
        id INTEGER PRIMARY KEY CHECK (id=1),
        weekly_budget REAL DEFAULT 200,
        savings_wish_pct REAL DEFAULT 30,
        weekly_wish_pct REAL DEFAULT 30,
        card_wish_pct REAL DEFAULT 30,
        safety_pct REAL DEFAULT 10,
        monthly_income REAL DEFAULT 0
    );
    INSERT OR IGNORE INTO settings(id) VALUES(1);

    CREATE TABLE IF NOT EXISTS accounts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        balance REAL NOT NULL DEFAULT 0
    );

    CREATE TABLE IF NOT EXISTS savings (
        id INTEGER PRIMARY KEY CHECK (id=1),
        amount REAL NOT NULL DEFAULT 0
    );
    INSERT OR IGNORE INTO savings(id, amount) VALUES(1, 0);

    CREATE TABLE IF NOT EXISTS cards (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        credit_limit REAL NOT NULL,
        used REAL NOT NULL DEFAULT 0,
        billing_day INTEGER,
        due_day INTEGER
    );

    CREATE TABLE IF NOT EXISTS debts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        description TEXT NOT NULL,
        amount REAL NOT NULL,
        due_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'Pendiente'
    );

    CREATE TABLE IF NOT EXISTS transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        description TEXT NOT NULL,
        category TEXT NOT NULL,
        amount REAL NOT NULL,
        method TEXT NOT NULL,
        card_id INTEGER,
        FOREIGN KEY(card_id) REFERENCES cards(id)
    );

    CREATE TABLE IF NOT EXISTS wishes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        price REAL NOT NULL,
        priority INTEGER DEFAULT 1,
        target_date TEXT,
        status TEXT DEFAULT 'Pendiente'
    );
    """)
    conn.commit()
    conn.close()
''',

"core/calculations.py": r'''
from datetime import date, timedelta
from database.connection import get_conn

def settings():
    c = get_conn()
    r = c.execute("SELECT * FROM settings WHERE id=1").fetchone()
    c.close()
    return r

def get_dashboard_metrics():
    c = get_conn()
    s = settings()
    cash = c.execute("SELECT COALESCE(SUM(balance),0) x FROM accounts").fetchone()["x"]
    savings = c.execute("SELECT amount FROM savings WHERE id=1").fetchone()["amount"]
    obligations = c.execute(
        "SELECT COALESCE(SUM(amount),0) x FROM debts WHERE status!='Pagada' AND date(due_date) >= date('now')"
    ).fetchone()["x"]
    month = date.today().strftime("%Y-%m")
    card_spend = c.execute(
        "SELECT COALESCE(SUM(amount),0) x FROM transactions WHERE method='Tarjeta' AND substr(date,1,7)=?",
        (month,)
    ).fetchone()["x"]
    yape_spend = c.execute(
        "SELECT COALESCE(SUM(amount),0) x FROM transactions WHERE method='Yape' AND substr(date,1,7)=?",
        (month,)
    ).fetchone()["x"]
    other_spend = c.execute(
        "SELECT COALESCE(SUM(amount),0) x FROM transactions WHERE method NOT IN ('Tarjeta','Yape') AND substr(date,1,7)=?",
        (month,)
    ).fetchone()["x"]
    cards = c.execute("SELECT * FROM cards").fetchall()
    available_credit = sum(max(0, r["credit_limit"] - r["used"]) for r in cards)
    card_wish_limit = available_credit * (s["card_wish_pct"] / 100)
    savings_wish = savings * (s["savings_wish_pct"] / 100)
    weekly_wish = s["weekly_budget"] * (s["weekly_wish_pct"] / 100)
    safety = cash * (s["safety_pct"] / 100)
    # Reserva una semana de presupuesto; se puede ajustar en Configuración.
    reserved_week = s["weekly_budget"]
    liquidity = cash - obligations - reserved_week - safety
    wish_capacity = max(0, min(
        max(0, liquidity),
        savings_wish + weekly_wish
    ))
    if liquidity >= 0 and obligations <= cash:
        status = "🟢"
    elif liquidity >= -max(1, safety):
        status = "🟡"
    else:
        status = "🔴"
    next_debts = c.execute(
        "SELECT description, amount, due_date FROM debts WHERE status!='Pagada' ORDER BY date(due_date) LIMIT 5"
    ).fetchall()
    c.close()
    return {
        "cash": cash, "savings": savings, "obligations": obligations,
        "liquidity": liquidity, "wish_capacity": wish_capacity,
        "card_spend": card_spend, "yape_spend": yape_spend, "other_spend": other_spend,
        "card_wish_limit": card_wish_limit, "status": status,
        "next_debts": next_debts
    }
''',

"pages/01_💵_Dinero.py": r'''
import streamlit as st
from database.connection import get_conn
st.header("💵 Dinero y cuentas")
c = get_conn()
rows = c.execute("SELECT * FROM accounts ORDER BY id").fetchall()
for r in rows:
    st.write(f"**{r['name']}** — S/ {r['balance']:,.2f}")
with st.form("account"):
    name = st.text_input("Nombre de cuenta / efectivo")
    balance = st.number_input("Saldo actual", min_value=0.0, step=10.0)
    if st.form_submit_button("Agregar / guardar"):
        if name:
            c.execute("INSERT INTO accounts(name,balance) VALUES(?,?)",(name,balance))
            c.commit()
            st.rerun()
st.divider()
st.subheader("Actualizar saldos")
for r in c.execute("SELECT * FROM accounts").fetchall():
    new = st.number_input(r["name"], value=float(r["balance"]), min_value=0.0, key=f"bal{r['id']}")
    if st.button(f"Actualizar {r['name']}", key=f"up{r['id']}"):
        c.execute("UPDATE accounts SET balance=? WHERE id=?",(new,r["id"]))
        c.commit(); st.rerun()
c.close()
''',

"pages/02_💳_Tarjetas.py": r'''
import streamlit as st
from database.connection import get_conn
c = get_conn()
st.header("💳 Tarjetas")
with st.form("card"):
    name = st.text_input("Tarjeta")
    limit = st.number_input("Línea de crédito", min_value=0.0, step=100.0)
    used = st.number_input("Crédito utilizado actual", min_value=0.0, step=50.0)
    billing = st.number_input("Día de facturación", min_value=1, max_value=31, value=15)
    due = st.number_input("Día límite de pago", min_value=1, max_value=31, value=30)
    if st.form_submit_button("Agregar tarjeta") and name:
        c.execute("INSERT INTO cards(name,credit_limit,used,billing_day,due_day) VALUES(?,?,?,?,?)",(name,limit,used,billing,due))
        c.commit(); st.rerun()
for r in c.execute("SELECT * FROM cards").fetchall():
    available = r["credit_limit"] - r["used"]
    st.subheader(r["name"])
    a,b,d = st.columns(3)
    a.metric("Línea", f"S/ {r['credit_limit']:,.2f}")
    b.metric("Utilizado", f"S/ {r['used']:,.2f}")
    d.metric("Disponible", f"S/ {available:,.2f}")
    st.caption(f"Facturación: día {r['billing_day']} · Pago: día {r['due_day']}")
c.close()
''',

"pages/03_🧾_Deudas.py": r'''
import streamlit as st
from datetime import date
from database.connection import get_conn
c = get_conn()
st.header("🧾 Deudas y vencimientos")
with st.form("debt"):
    desc = st.text_input("Descripción")
    amount = st.number_input("Monto", min_value=0.0, step=10.0)
    due = st.date_input("Fecha de vencimiento", value=date.today())
    if st.form_submit_button("Agregar deuda") and desc:
        c.execute("INSERT INTO debts(description,amount,due_date) VALUES(?,?,?)",(desc,amount,due.isoformat()))
        c.commit(); st.rerun()
rows = c.execute("SELECT * FROM debts ORDER BY date(due_date)").fetchall()
for r in rows:
    st.write(f"**{r['due_date']}** · {r['description']} · **S/ {r['amount']:,.2f}** · {r['status']}")
    if r["status"] != "Pagada" and st.button("Marcar pagada", key=f"paid{r['id']}"):
        c.execute("UPDATE debts SET status='Pagada' WHERE id=?",(r["id"],))
        c.commit(); st.rerun()
c.close()
''',

"pages/04_📱_Movimientos.py": r'''
import streamlit as st
from datetime import date
from database.connection import get_conn
c = get_conn()
st.header("📱 Movimientos")
cards = c.execute("SELECT * FROM cards").fetchall()
card_map = {r["name"]: r["id"] for r in cards}
with st.form("tx"):
    d = st.date_input("Fecha", date.today())
    desc = st.text_input("Descripción")
    category = st.selectbox("Categoría", ["Alimentación","Transporte","Compras","Servicios","Salud","Educación","Ocio","Otros"])
    amount = st.number_input("Monto", min_value=0.0, step=5.0)
    method = st.selectbox("Medio", ["Tarjeta","Yape","Efectivo","Cuenta bancaria"])
    card_name = st.selectbox("Tarjeta (si aplica)", ["—"] + list(card_map.keys()))
    if st.form_submit_button("Registrar movimiento") and desc and amount > 0:
        card_id = card_map.get(card_name)
        c.execute("INSERT INTO transactions(date,description,category,amount,method,card_id) VALUES(?,?,?,?,?,?)",
                  (d.isoformat(),desc,category,amount,method,card_id))
        if method == "Tarjeta" and card_id:
            c.execute("UPDATE cards SET used=used+? WHERE id=?",(amount,card_id))
        c.commit(); st.rerun()
st.divider()
rows = c.execute("SELECT * FROM transactions ORDER BY date DESC,id DESC LIMIT 100").fetchall()
for r in rows:
    st.write(f"**{r['date']}** · {r['description']} · {r['category']} · **S/ {r['amount']:,.2f}** · {r['method']}")
c.close()
''',

"pages/05_💰_Ahorros.py": r'''
import streamlit as st
from database.connection import get_conn
c = get_conn()
st.header("💰 Ahorros")
current = c.execute("SELECT amount FROM savings WHERE id=1").fetchone()["amount"]
st.metric("Ahorro total", f"S/ {current:,.2f}")
new = st.number_input("Ahorro total actualizado", min_value=0.0, value=float(current), step=50.0)
if st.button("Actualizar ahorro"):
    c.execute("UPDATE savings SET amount=? WHERE id=1",(new,)); c.commit(); st.rerun()
s = c.execute("SELECT * FROM settings WHERE id=1").fetchone()
st.info(f"Con tu regla actual del {s['savings_wish_pct']:.0f}%, tu fondo de deseos desde ahorros sería S/ {new*s['savings_wish_pct']/100:,.2f}.")
c.close()
''',

"pages/06_🎯_Deseos.py": r'''
import streamlit as st
from datetime import date
from database.connection import get_conn
from core.calculations import get_dashboard_metrics
c = get_conn()
st.header("🎯 Lista de deseos")
with st.form("wish"):
    name = st.text_input("Deseo")
    price = st.number_input("Precio", min_value=0.0, step=10.0)
    priority = st.slider("Prioridad",1,3,2)
    target = st.date_input("Fecha deseada", date.today())
    if st.form_submit_button("Agregar deseo") and name:
        c.execute("INSERT INTO wishes(name,price,priority,target_date) VALUES(?,?,?,?)",(name,price,priority,target.isoformat()))
        c.commit(); st.rerun()
m = get_dashboard_metrics()
st.metric("🎯 Capacidad actual para deseos", f"S/ {m['wish_capacity']:,.2f}")
for r in c.execute("SELECT * FROM wishes ORDER BY priority DESC,id").fetchall():
    if r["price"] <= m["wish_capacity"]:
        badge = "🟢"
    elif r["price"] <= m["card_wish_limit"]:
        badge = "🟡"
    else:
        badge = "🔴"
    st.write(f"{badge} **{r['name']}** — S/ {r['price']:,.2f} · prioridad {'⭐'*r['priority']} · objetivo {r['target_date']}")
c.close()
''',

"pages/07_⚙️_Configuración.py": r'''
import streamlit as st
from database.connection import get_conn
c = get_conn()
st.header("⚙️ Configuración de tus reglas")
s = c.execute("SELECT * FROM settings WHERE id=1").fetchone()
with st.form("settings"):
    weekly = st.number_input("Presupuesto semanal", min_value=0.0, value=float(s["weekly_budget"]), step=10.0)
    savings_pct = st.slider("% del ahorro permitido para deseos",0,100,int(s["savings_wish_pct"]))
    weekly_pct = st.slider("% del presupuesto semanal destinado a deseos",0,100,int(s["weekly_wish_pct"]))
    card_pct = st.slider("% del crédito disponible permitido para deseos",0,100,int(s["card_wish_pct"]))
    safety_pct = st.slider("% de dinero reservado como margen de seguridad",0,50,int(s["safety_pct"]))
    income = st.number_input("Ingreso mensual esperado", min_value=0.0, value=float(s["monthly_income"]), step=100.0)
    if st.form_submit_button("Guardar reglas"):
        c.execute("""UPDATE settings SET weekly_budget=?, savings_wish_pct=?, weekly_wish_pct=?,
                     card_wish_pct=?, safety_pct=?, monthly_income=? WHERE id=1""",
                  (weekly,savings_pct,weekly_pct,card_pct,safety_pct,income))
        c.commit(); st.success("Reglas actualizadas.")
st.caption("Las reglas son personales y configurables. La app no es asesoría financiera profesional.")
c.close()
''',

"requirements.txt": "streamlit>=1.40\n",
"README.md": r'''
# 💰 LÍQUIDA

**Tu dinero, antes de gastarlo.**

MVP de una app de planificación de liquidez personal construida con Python + Streamlit + SQLite.

## Funciones
- Dinero disponible por cuentas/efectivo.
- Ahorro total y porcentaje permitido para deseos.
- Tarjetas: línea, utilizado y disponible.
- Deudas con fechas de vencimiento.
- Registro de movimientos: Tarjeta, Yape, efectivo y cuenta bancaria.
- Lista de deseos.
- Presupuesto semanal.
- Margen de seguridad.
- Cálculo dinámico de liquidez y capacidad para deseos.
- Semáforo financiero.
- Configuración de porcentajes 10–100%.

## Ejecutar localmente

```bash
pip install -r requirements.txt
streamlit run app.py
```

## Subir a GitHub
1. Crea un repositorio llamado `LIQUIDA`.
2. Sube todos los archivos manteniendo la estructura.
3. En Streamlit Community Cloud selecciona el repositorio y `app.py`.
4. Deploy.

## Importante
Este MVP guarda los datos en SQLite local. Para una versión multi-dispositivo/multiusuario conviene migrar a PostgreSQL/Supabase y añadir autenticación.
''',

".gitignore": "__pycache__/\n*.pyc\n*.db\n.streamlit/secrets.toml\n",
}

for rel, content in files.items():
    p = root / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(textwrap.dedent(content).lstrip(), encoding="utf-8")

# Add package markers
(root/"core"/"__init__.py").write_text("", encoding="utf-8")
(root/"database"/"__init__.py").write_text("", encoding="utf-8")

zip_path = Path("/mnt/data/LIQUIDA_MVP.zip")
with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
    for p in root.rglob("*"):
        if p.is_file():
            z.write(p, p.relative_to(root.parent))

print(f"Proyecto creado: {root}")
print(f"ZIP: {zip_path}")
print("Archivos:", len([p for p in root.rglob("*") if p.is_file()]))
