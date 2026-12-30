import os, sys, json, sqlite3, hashlib, secrets, hmac, tempfile, subprocess
from pathlib import Path
from datetime import datetime, date
import tkinter as tk
from tkinter import ttk, messagebox, simpledialog, filedialog

APP_NAME = "Kamal Khan & Brother's Hardware Store"
STORE_ADDRESS = "Sabzi Gali, Wana"
STORE_PHONE = "0307-7757530"


def data_dir():
    base = Path(os.environ.get('LOCALAPPDATA', str(Path.home()))) / 'KamalHardwareStore'
    base.mkdir(parents=True, exist_ok=True)
    return base

DB_PATH = data_dir() / 'store.db'

class StoreDB:
    def __init__(self):
        self.conn = sqlite3.connect(DB_PATH)
        self.conn.row_factory = sqlite3.Row
        self.conn.execute('PRAGMA foreign_keys=ON')
        self.setup()

    def setup(self):
        c = self.conn.cursor()
        c.executescript('''
        CREATE TABLE IF NOT EXISTS items(id INTEGER PRIMARY KEY, name TEXT UNIQUE NOT NULL, unit TEXT NOT NULL, purchase REAL NOT NULL DEFAULT 0, sale REAL NOT NULL DEFAULT 0, stock REAL NOT NULL DEFAULT 0, item_code TEXT DEFAULT '', category TEXT DEFAULT 'General', max_stock REAL NOT NULL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS bills(id INTEGER PRIMARY KEY, bill_no TEXT UNIQUE, created TEXT, customer TEXT, phone TEXT, payment_type TEXT, total REAL, received REAL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS bill_lines(id INTEGER PRIMARY KEY, bill_id INTEGER REFERENCES bills(id) ON DELETE CASCADE, item_name TEXT, qty REAL, unit TEXT, purchase REAL, sale REAL, total REAL);
        CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE IF NOT EXISTS stock_log(id INTEGER PRIMARY KEY, created TEXT, item_name TEXT, qty REAL, note TEXT);
        CREATE TABLE IF NOT EXISTS purchases(id INTEGER PRIMARY KEY, created TEXT, supplier TEXT, item_name TEXT, qty REAL, unit TEXT, unit_cost REAL, total REAL);
        CREATE TABLE IF NOT EXISTS expenses(id INTEGER PRIMARY KEY, created TEXT, category TEXT, note TEXT, amount REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS collections(id INTEGER PRIMARY KEY, bill_id INTEGER, created TEXT, amount REAL);
        CREATE TABLE IF NOT EXISTS suppliers(name TEXT PRIMARY KEY, phone TEXT DEFAULT '', opening_balance REAL NOT NULL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS supplier_payments(id INTEGER PRIMARY KEY, supplier TEXT NOT NULL, created TEXT NOT NULL, amount REAL NOT NULL, note TEXT DEFAULT '');
        ''')
        # Safe, additive migrations: existing rows and database path are preserved.
        cols={r['name'] for r in self.conn.execute('PRAGMA table_info(bills)')}
        if 'subtotal' not in cols:
            self.conn.execute('ALTER TABLE bills ADD COLUMN subtotal REAL NOT NULL DEFAULT 0')
            self.conn.execute('UPDATE bills SET subtotal=total WHERE subtotal=0')
        if 'discount' not in cols:
            self.conn.execute('ALTER TABLE bills ADD COLUMN discount REAL NOT NULL DEFAULT 0')
        item_cols={r['name'] for r in self.conn.execute('PRAGMA table_info(items)')}
        if 'item_code' not in item_cols: self.conn.execute("ALTER TABLE items ADD COLUMN item_code TEXT DEFAULT ''")
        if 'category' not in item_cols: self.conn.execute("ALTER TABLE items ADD COLUMN category TEXT DEFAULT 'General'")
        if 'max_stock' not in item_cols: self.conn.execute('ALTER TABLE items ADD COLUMN max_stock REAL NOT NULL DEFAULT 0')
        # Preserve historical received amounts in the collections ledger on first upgrade.
        self.conn.execute('''INSERT INTO collections(bill_id,created,amount)
            SELECT b.id, COALESCE(NULLIF(b.created,''),datetime('now')), b.received
            FROM bills b WHERE b.received>0 AND NOT EXISTS
            (SELECT 1 FROM collections c WHERE c.bill_id=b.id)''')
        self.conn.commit()

    def setting(self, key):
        r = self.conn.execute('SELECT value FROM settings WHERE key=?', (key,)).fetchone()
        return r['value'] if r else None

    def set_setting(self, key, value):
        self.conn.execute('INSERT OR REPLACE INTO settings(key,value) VALUES(?,?)', (key, value)); self.conn.commit()

    def verify_profit_password(self, password):
        stored = self.setting('profit_password')
        if not stored: return False
        salt, digest = stored.split('$', 1)
        check = hashlib.pbkdf2_hmac('sha256', password.encode(), bytes.fromhex(salt), 240000).hex()
        return hmac.compare_digest(check, digest)

    def set_profit_password(self, password):
        salt = secrets.token_bytes(16)
        digest = hashlib.pbkdf2_hmac('sha256', password.encode(), salt, 240000).hex()
        self.set_setting('profit_password', salt.hex() + '$' + digest)

class App(tk.Tk):
    def __init__(self):
        super().__init__()
        self.db = StoreDB()
        self.auto_backup()
        self.title(APP_NAME)
        self.geometry('1120x720')
        self.minsize(980, 620)
        self.configure(bg='#fff5f5')
        self.style = ttk.Style(self); self.style.theme_use('clam')
        self.style.configure('TButton', padding=8, background='#b91c1c',
                              foreground='white', font=('Segoe UI', 10, 'bold'))
        self.style.map('TButton',
                       background=[('active', '#991b1b'), ('pressed', '#7f1d1d')],
                       foreground=[('disabled', '#eeeeee')])
        self.style.configure('TNotebook', background='#fff5f5', borderwidth=0)
        self.style.configure('TNotebook.Tab', padding=(14, 9),
                             background='#f3dada', foreground='#7f1d1d',
                             font=('Segoe UI', 10, 'bold'))
        self.style.map('TNotebook.Tab',
                       background=[('selected', '#b91c1c'), ('active', '#fecaca')],
                       foreground=[('selected', 'white'), ('active', '#7f1d1d')])
        self.style.configure('TFrame', background='#fffafa')
        self.style.configure('TLabel', background='#fffafa', foreground='#292929')
        self.style.configure('TLabelframe', background='#fffafa',
                             bordercolor='#dc8b8b')
        self.style.configure('TLabelframe.Label', background='#fffafa',
                             foreground='#991b1b', font=('Segoe UI', 10, 'bold'))
        self.style.configure('Treeview', background='white', fieldbackground='white',
                             foreground='#292929', rowheight=29,
                             font=('Segoe UI', 10))
        self.style.configure('Treeview.Heading', background='#b91c1c',
                             foreground='white', font=('Segoe UI', 10, 'bold'))
        self.style.map('Treeview.Heading',
                       background=[('active', '#991b1b')])
        self.style.configure('Treeview', rowheight=27, font=('Segoe UI', 10))
        self.style.configure('Treeview.Heading', font=('Segoe UI', 10, 'bold'))
        self.build_ui()
        if not self.db.setting('profit_password'):
            self.after(400, self.first_password_setup)
        self.refresh_all()

    def build_ui(self):
        header = tk.Frame(self, bg='#991b1b', padx=18, pady=12); header.pack(fill='x')
        tk.Label(header, text='KHS   |   '+APP_NAME, bg='#991b1b', fg='white', font=('Segoe UI', 17, 'bold')).pack(anchor='w')
        tk.Label(header, text=f'{STORE_ADDRESS}   |   Phone: {STORE_PHONE}', bg='#991b1b', fg='#ffe4e6', font=('Segoe UI', 10)).pack(anchor='w', pady=(3,0))
        self.tabs = ttk.Notebook(self); self.tabs.pack(fill='both', expand=True, padx=12, pady=12)
        self.dashboard = ttk.Frame(self.tabs, padding=12); self.items_tab = ttk.Frame(self.tabs, padding=12)
        self.bill_tab = ttk.Frame(self.tabs, padding=12); self.history_tab = ttk.Frame(self.tabs, padding=12)
        self.daily_tab = ttk.Frame(self.tabs, padding=12); self.profit_tab = ttk.Frame(self.tabs, padding=12)
        self.purchase_tab = ttk.Frame(self.tabs, padding=12); self.supplier_tab = ttk.Frame(self.tabs, padding=12); self.customer_tab = ttk.Frame(self.tabs, padding=12); self.backup_tab = ttk.Frame(self.tabs, padding=12)
        for frame, title in [(self.dashboard,'Dashboard'),(self.items_tab,'Items & Stock'),(self.bill_tab,'New Bill'),(self.history_tab,'Bill History'),(self.purchase_tab,'Purchases & Expenses'),(self.supplier_tab,'Supplier Accounts'),(self.customer_tab,'Customer Accounts'),(self.daily_tab,'Sales Reports'),(self.profit_tab,'Private Profit Report'),(self.backup_tab,'Backup & Restore')]: self.tabs.add(frame, text=title)
        self.build_dashboard(); self.build_items(); self.build_bill(); self.build_history(); self.build_daily(); self.build_profit(); self.build_purchases(); self.build_suppliers(); self.build_customers(); self.build_backup()

    def tree(self, parent, cols, headings, widths=None, height=12):
        wrap=ttk.Frame(parent); wrap.pack(fill='both', expand=True, pady=6)
        t=ttk.Treeview(wrap, columns=cols, show='headings', height=height)
        for i,col in enumerate(cols):
            t.heading(col,text=headings[i]); t.column(col,width=(widths[i] if widths else 120),anchor='w')
        sy=ttk.Scrollbar(wrap,orient='vertical',command=t.yview); t.configure(yscrollcommand=sy.set)
        t.pack(side='left',fill='both',expand=True); sy.pack(side='right',fill='y')
        return t

    def draw_bar_chart(self, canvas, values, title):
        canvas.delete('all')
        width=max(canvas.winfo_width(),650); height=int(canvas['height'])
        canvas.create_text(12,12,anchor='nw',text=title,font=('Segoe UI',10,'bold'),fill='#7f1d1d')
        if not values:
            canvas.create_text(width//2,height//2,text='No data for this period',fill='#666')
            return
        max_value=max([abs(v) for _,v in values]+[1.0]); left=115; right=width-20; top=38; bottom=height-28
        usable=max(1,right-left); slot=usable/len(values); barw=max(8,min(42,slot*0.58))
        canvas.create_line(left,bottom,right,bottom,fill='#777')
        for i,(label,value) in enumerate(values):
            x=left+slot*(i+0.5); bar_h=(abs(value)/max_value)*(bottom-top-8); y=bottom-bar_h
            fill='#b91c1c' if value>=0 else '#d97706'
            canvas.create_rectangle(x-barw/2,y,x+barw/2,bottom,fill=fill,outline='')
            canvas.create_text(x,bottom+12,text=str(label),font=('Segoe UI',8),anchor='n')
            canvas.create_text(x,max(top,y-8),text=f'{value:,.0f}',font=('Segoe UI',8),anchor='s')

    def build_dashboard(self):
        ttk.Label(self.dashboard,text='Store Overview',font=('Segoe UI',16,'bold')).pack(anchor='w',pady=(0,12))
        self.dash_text=ttk.Label(self.dashboard,text='',font=('Segoe UI',13),justify='left'); self.dash_text.pack(anchor='w',pady=8)
        actions=ttk.Frame(self.dashboard); actions.pack(anchor='w',pady=8)
        ttk.Button(actions,text='Refresh Dashboard',command=self.refresh_all).pack(side='left',padx=(0,8))
        ttk.Button(actions,text='Export All Accounts to Excel',command=self.export_excel).pack(side='left',padx=4)
        ttk.Label(self.dashboard,text='Data is saved automatically on this computer. Excel export creates a separate report and does not change store data.',foreground='#555').pack(anchor='w',pady=12)

    def build_items(self):
        form=ttk.LabelFrame(self.items_tab,text='Add / Edit Item',padding=10); form.pack(fill='x')
        self.item_name=tk.StringVar(); self.item_code=tk.StringVar(); self.item_category=tk.StringVar(value='General'); self.item_unit=tk.StringVar(value='PCS'); self.item_purchase=tk.StringVar(value='0'); self.item_sale=tk.StringVar(value='0'); self.item_stock=tk.StringVar(value='0'); self.item_max_stock=tk.StringVar(value='0')
        fields=[('Item Name',self.item_name),('Item Code / Barcode',self.item_code),('Category',self.item_category),('Unit',self.item_unit),('Purchase Price',self.item_purchase),('Sale Price',self.item_sale),('Opening / Current Stock',self.item_stock),('Maximum Stock (0 = off)',self.item_max_stock)]
        for i,(label,var) in enumerate(fields):
            ttk.Label(form,text=label).grid(row=0,column=i,sticky='w',padx=3)
            if label=='Unit': w=ttk.Combobox(form,textvariable=var,values=['PCS','KG','Dozen','Meter','Foot'],width=9,state='readonly')
            else: w=ttk.Entry(form,textvariable=var,width=14)
            w.grid(row=1,column=i,padx=4,pady=5,sticky='ew')
        ttk.Button(form,text='Save Item',command=self.save_item).grid(row=1,column=8,padx=6)
        ttk.Button(form,text='Clear',command=self.clear_item_form).grid(row=1,column=9,padx=4)
        bar=ttk.Frame(self.items_tab); bar.pack(fill='x',pady=5)
        ttk.Button(bar,text='Add Stock to Selected Item',command=self.add_stock).pack(side='left',padx=3)
        ttk.Button(bar,text='Delete Selected Item',command=self.delete_item).pack(side='left',padx=3)
        ttk.Button(bar,text='All Stock',command=lambda:self.stock_filter.set('All')).pack(side='left',padx=3)
        ttk.Button(bar,text='Low Stock',command=lambda:self.stock_filter.set('Low')).pack(side='left',padx=3)
        ttk.Button(bar,text='Out of Stock',command=lambda:self.stock_filter.set('Out')).pack(side='left',padx=3)
        ttk.Button(bar,text='Overstock',command=lambda:self.stock_filter.set('Over')).pack(side='left',padx=3)
        ttk.Button(bar,text='Import Old JSON Data',command=self.import_json).pack(side='right',padx=3)
        searchbar=ttk.Frame(self.items_tab); searchbar.pack(fill='x',pady=(4,7))
        ttk.Label(searchbar,text='Search Items:').pack(side='left',padx=(3,7))
        self.item_search=tk.StringVar(); self.stock_filter=tk.StringVar(value='All')
        self.stock_filter.trace_add('write',lambda *_:self.refresh_items())
        search_entry=ttk.Entry(searchbar,textvariable=self.item_search,width=38)
        search_entry.pack(side='left',fill='x',expand=True)
        ttk.Button(searchbar,text='Clear Search',command=lambda:self.item_search.set('')).pack(side='left',padx=6)
        self.item_search.trace_add('write',lambda *_:self.refresh_items())
        self.items_count=ttk.Label(searchbar,text='')
        self.items_count.pack(side='right',padx=8)
        self.items_tree=self.tree(self.items_tab,('name','code','category','unit','purchase','sale','stock','max_stock'),('Item','Code / Barcode','Category','Unit','Purchase','Sale','Stock','Max Stock'),[180,120,105,65,90,90,75,85])
        self.items_tree.bind('<<TreeviewSelect>>',self.select_item)

    def clear_item_form(self):
        self.item_name.set(''); self.item_code.set(''); self.item_category.set('General'); self.item_unit.set('PCS'); self.item_purchase.set('0'); self.item_sale.set('0'); self.item_stock.set('0'); self.item_max_stock.set('0')

    def save_item(self):
        name=self.item_name.get().strip()
        if not name: return messagebox.showwarning('Missing Information','Enter an item name.')
        try: purchase=float(self.item_purchase.get()); sale=float(self.item_sale.get()); stock=float(self.item_stock.get()); max_stock=float(self.item_max_stock.get() or 0)
        except ValueError: return messagebox.showerror('Invalid Number','Prices and stock must be numbers.')
        if min(purchase,sale,stock,max_stock)<0: return messagebox.showerror('Invalid Number','Values cannot be negative.')
        try:
            self.db.conn.execute('INSERT INTO items(name,unit,purchase,sale,stock,item_code,category,max_stock) VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(name) DO UPDATE SET unit=excluded.unit,purchase=excluded.purchase,sale=excluded.sale,stock=excluded.stock,item_code=excluded.item_code,category=excluded.category,max_stock=excluded.max_stock',(name,self.item_unit.get(),purchase,sale,stock,self.item_code.get().strip(),self.item_category.get().strip() or 'General',max_stock)); self.db.conn.commit()
            self.clear_item_form(); self.refresh_all(); messagebox.showinfo('Saved','Item saved successfully.')
        except sqlite3.Error as e: messagebox.showerror('Database Error',str(e))

    def select_item(self,_=None):
        sel=self.items_tree.selection()
        if not sel:return
        vals=self.items_tree.item(sel[0],'values'); self.item_name.set(vals[0]); self.item_code.set(vals[1]); self.item_category.set(vals[2]); self.item_unit.set(vals[3]); self.item_purchase.set(vals[4]); self.item_sale.set(vals[5]); self.item_stock.set(vals[6]); self.item_max_stock.set(vals[7] if len(vals)>7 else '0')

    def add_stock(self):
        sel=self.items_tree.selection()
        if not sel:return messagebox.showwarning('Select Item','Select an item first.')
        name=self.items_tree.item(sel[0],'values')[0]
        qty=simpledialog.askfloat('Add Stock',f'Quantity to add for {name}:',minvalue=0.0001)
        if qty is None:return
        self.db.conn.execute('UPDATE items SET stock=stock+? WHERE name=?',(qty,name)); self.db.conn.execute('INSERT INTO stock_log(created,item_name,qty,note) VALUES(?,?,?,?)',(datetime.now().isoformat(timespec='seconds'),name,qty,'Stock added')); self.db.conn.commit(); self.refresh_all()

    def delete_item(self):
        sel=self.items_tree.selection()
        if not sel:return
        name=self.items_tree.item(sel[0],'values')[0]
        if messagebox.askyesno('Confirm Delete',f'Delete {name}? Existing bills will remain.'):
            self.db.conn.execute('DELETE FROM items WHERE name=?',(name,)); self.db.conn.commit(); self.clear_item_form(); self.refresh_all()

    def import_json(self):
        folder=filedialog.askdirectory(title='Choose folder containing items.json and bills.json')
        if not folder:return
        ip=Path(folder)/'items.json'; bp=Path(folder)/'bills.json'
        if not ip.exists() and not bp.exists():return messagebox.showerror('Files Not Found','No items.json or bills.json found in that folder.')
        try:
            if ip.exists():
                raw=json.loads(ip.read_text(encoding='utf-8'))
                if isinstance(raw,dict):
                    for name,v in raw.items():
                        if not isinstance(v,dict):continue
                        self.db.conn.execute('INSERT INTO items(name,unit,purchase,sale,stock) VALUES(?,?,?,?,?) ON CONFLICT(name) DO NOTHING',(name,v.get('unit','PCS'),float(v.get('purchase',0)),float(v.get('price',v.get('sale',0))),float(v.get('stock',0))))
            if bp.exists():
                bills=json.loads(bp.read_text(encoding='utf-8'))
                for b in bills if isinstance(bills,list) else []:
                    billno=str(b.get('bill_no') or ('OLD-'+secrets.token_hex(5)))
                    cur=self.db.conn.execute('INSERT OR IGNORE INTO bills(bill_no,created,customer,phone,payment_type,total,received) VALUES(?,?,?,?,?,?,?)',(billno,str(b.get('date',''))+' '+str(b.get('time','')),b.get('customer_name',''),b.get('customer_phone',''),'Credit' if b.get('payment_type')=='Credit' else 'Cash',float(b.get('total',0)),float(b.get('received',b.get('total',0)))))
                    if cur.lastrowid:
                        bid=cur.lastrowid
                        for line in b.get('items',[]):
                            self.db.conn.execute('INSERT INTO bill_lines(bill_id,item_name,qty,unit,purchase,sale,total) VALUES(?,?,?,?,?,?,?)',(bid,line.get('item',''),float(line.get('quantity',0)),line.get('unit','PCS'),float(line.get('purchase',0)),float(line.get('price',0)),float(line.get('total',0))))
            self.db.conn.commit(); self.refresh_all(); messagebox.showinfo('Import Complete','Old data imported where available. Existing records were not overwritten. Check item purchase prices; old files may not contain them.')
        except Exception as e: self.db.conn.rollback(); messagebox.showerror('Import Failed',str(e))

    def build_bill(self):
        top=ttk.Frame(self.bill_tab); top.pack(fill='x')
        self.customer=tk.StringVar(); self.customer_phone=tk.StringVar()
        self.payment=tk.StringVar(value='Cash'); self.bill_item=tk.StringVar()
        self.bill_qty=tk.StringVar(value='1'); self.bill_discount=tk.StringVar(value='0')
        self.bill_received=tk.StringVar(value='0')
        for label,var in [('Customer Name',self.customer),('Customer Phone',self.customer_phone)]:
            ttk.Label(top,text=label).pack(side='left',padx=(4,2)); ttk.Entry(top,textvariable=var,width=20).pack(side='left',padx=3)
        ttk.Label(top,text='Payment Default').pack(side='left',padx=(8,2))
        payment_box=ttk.Combobox(top,textvariable=self.payment,values=['Cash','Credit'],state='readonly',width=9)
        payment_box.pack(side='left')
        payment_box.bind('<<ComboboxSelected>>',self.payment_default_changed)
        ttk.Label(top,text='Discount (PKR)').pack(side='left',padx=(8,2))
        ttk.Entry(top,textvariable=self.bill_discount,width=9).pack(side='left')
        ttk.Label(top,text='Received (PKR)').pack(side='left',padx=(8,2))
        ttk.Entry(top,textvariable=self.bill_received,width=11).pack(side='left')
        self.bill_balance_label=ttk.Label(self.bill_tab,text='Grand Total: PKR 0.00   Received: PKR 0.00   Balance Due: PKR 0.00',font=('Segoe UI',11,'bold'))
        self.bill_balance_label.pack(anchor='w',pady=(5,0))
        self.bill_discount.trace_add('write',lambda *_:self.refresh_cart())
        self.bill_received.trace_add('write',lambda *_:self.refresh_cart())
        add=ttk.LabelFrame(self.bill_tab,text='Add Item to Bill',padding=8); add.pack(fill='x',pady=10)
        ttk.Label(add,text='Item Name / Code / Barcode').grid(row=0,column=0); self.bill_item_combo=ttk.Combobox(add,textvariable=self.bill_item,width=32,state='normal'); self.bill_item_combo.grid(row=1,column=0,padx=5); self.bill_item_combo.bind('<KeyRelease>',self.filter_bill_items)
        ttk.Label(add,text='Quantity').grid(row=0,column=1); ttk.Entry(add,textvariable=self.bill_qty,width=12).grid(row=1,column=1,padx=5)
        ttk.Button(add,text='Add to Bill',command=self.add_bill_line).grid(row=1,column=2,padx=8)
        # Most USB barcode scanners type the code and send Enter; this adds the scanned item.
        self.bill_item_combo.bind('<Return>',self.scan_barcode_enter)
        self.cart_tree=self.tree(self.bill_tab,('item','qty','unit','price','total'),('Item','Quantity','Unit','Sale Price','Total'),[300,120,100,140,140],height=10)
        bottom=ttk.Frame(self.bill_tab); bottom.pack(fill='x',pady=6)
        self.bill_total=ttk.Label(bottom,text='Grand Total: PKR 0.00',font=('Segoe UI',15,'bold')); self.bill_total.pack(side='left')
        ttk.Button(bottom,text='Change Quantity',command=self.edit_bill_line).pack(side='right',padx=4)
        ttk.Button(bottom,text='Remove Selected',command=self.remove_bill_line).pack(side='right',padx=4)
        ttk.Button(bottom,text='Save Bill & Print',command=self.save_bill).pack(side='right',padx=4)
        self.cart=[]

    def scan_barcode_enter(self,event=None):
        self.add_bill_line()
        self.bill_item.set('')
        self.filter_bill_items()
        return 'break'

    def filter_bill_items(self,event=None):
        term=self.bill_item.get().strip().casefold()
        rows=self.db.conn.execute('SELECT name,item_code,category FROM items ORDER BY name').fetchall()
        matches=[r['name'] for r in rows if not term or term in r['name'].casefold() or term in str(r['item_code'] or '').casefold() or term in str(r['category'] or '').casefold()]
        self.bill_item_combo['values']=matches

    def add_bill_line(self):
        typed=self.bill_item.get().strip()
        row=self.db.conn.execute('SELECT * FROM items WHERE name=? OR item_code=?',(typed,typed)).fetchone()
        if row: name=row['name']
        else: name=typed; row=None
        if not row: row=self.db.conn.execute('SELECT * FROM items WHERE name LIKE ? OR item_code LIKE ? ORDER BY name LIMIT 1',(f'%{typed}%',f'%{typed}%')).fetchone()
        if not row:return messagebox.showwarning('Select Item','Choose an item.')
        try: qty=float(self.bill_qty.get())
        except ValueError:return messagebox.showerror('Invalid Quantity','Enter a valid quantity.')
        if qty<=0:return messagebox.showerror('Invalid Quantity','Quantity must be greater than zero.')
        already=sum(x['qty'] for x in self.cart if x['name']==name)
        if qty+already>row['stock']:return messagebox.showerror('Insufficient Stock',f'Available stock: {row["stock"]} {row["unit"]}')
        self.cart.append({'name':name,'qty':qty,'unit':row['unit'],'purchase':row['purchase'],'sale':row['sale'],'total':qty*row['sale']})
        # With Cash selected, prefill the full bill when no amount has been entered yet.
        try: current_received=float(self.bill_received.get() or 0)
        except ValueError: current_received=0
        if self.payment.get()=='Cash' and current_received==0:
            new_total=sum(x['total'] for x in self.cart)-max(0,float(self.bill_discount.get() or 0))
            self.bill_received.set(f'{max(0,new_total):.2f}')
        self.refresh_cart()

    def payment_default_changed(self,event=None):
        # Cash fills the full amount by default; Credit starts at zero.
        subtotal=sum(x['total'] for x in self.cart)
        try: discount=float(self.bill_discount.get() or 0)
        except ValueError: discount=0
        total=max(0,subtotal-discount)
        self.bill_received.set(f'{total:.2f}' if self.payment.get()=='Cash' else '0')
        self.refresh_cart()

    def refresh_cart(self):
        self.cart_tree.delete(*self.cart_tree.get_children())
        for x in self.cart:self.cart_tree.insert('', 'end',values=(x['name'],x['qty'],x['unit'],f"{x['sale']:.2f}",f"{x['total']:.2f}"))
        subtotal=sum(x['total'] for x in self.cart)
        try: discount=float(self.bill_discount.get() or 0)
        except ValueError: discount=0
        total=max(0,subtotal-max(0,discount))
        try: received=float(self.bill_received.get() or 0)
        except ValueError: received=0
        balance=total-received
        self.bill_total.config(text=f"Subtotal: {subtotal:,.2f}   Discount: {max(0,discount):,.2f}   Grand Total: PKR {total:,.2f}")
        self.bill_balance_label.config(text=f"Grand Total: PKR {total:,.2f}    Received: PKR {received:,.2f}    Balance Due: PKR {balance:,.2f}")

    def edit_bill_line(self):
        sel=self.cart_tree.selection()
        if not sel:return messagebox.showwarning('Select Item','Select a bill item first.')
        idx=self.cart_tree.index(sel[0]); line=self.cart[idx]
        qty=simpledialog.askfloat('Change Quantity',f"New quantity for {line['name']} (available stock: {self.db.conn.execute('SELECT stock FROM items WHERE name=?',(line['name'],)).fetchone()['stock'] + line['qty']:g}):",initialvalue=line['qty'],minvalue=0.0001,parent=self)
        if qty is None:return
        available=self.db.conn.execute('SELECT stock FROM items WHERE name=?',(line['name'],)).fetchone()['stock']
        other_qty=sum(x['qty'] for j,x in enumerate(self.cart) if j!=idx and x['name']==line['name'])
        if qty+other_qty>available:return messagebox.showerror('Insufficient Stock',f'Available stock: {available-other_qty:g}')
        line['qty']=qty; line['total']=qty*line['sale']; self.refresh_cart()

    def remove_bill_line(self):
        sel=self.cart_tree.selection()
        if sel:
            idx=self.cart_tree.index(sel[0]); self.cart.pop(idx); self.refresh_cart()

    def save_bill(self):
        if not self.cart:return messagebox.showwarning('Empty Bill','Add at least one item.')
        subtotal=sum(x['total'] for x in self.cart)
        try: discount=float(self.bill_discount.get() or 0)
        except ValueError:return messagebox.showerror('Invalid Discount','Enter a valid discount amount.')
        if discount<0 or discount>subtotal:return messagebox.showerror('Invalid Discount','Discount cannot be negative or greater than the bill subtotal.')
        total=subtotal-discount
        try: received=float(self.bill_received.get() or 0)
        except ValueError:return messagebox.showerror('Invalid Received Amount','Enter a valid received amount.')
        if received<0 or received>total:
            return messagebox.showerror('Invalid Received Amount',f'Received amount must be between 0 and PKR {total:,.2f}.')
        balance=total-received
        # The saved status reflects whether any balance remains, not merely the default selector.
        payment_type='Cash' if balance<=0.005 else 'Credit'
        now=datetime.now(); billno=now.strftime('KHS-%Y%m%d-%H%M%S')
        try:
            cur=self.db.conn.execute('INSERT INTO bills(bill_no,created,customer,phone,payment_type,total,received,subtotal,discount) VALUES(?,?,?,?,?,?,?,?,?)',(billno,now.isoformat(timespec='seconds'),self.customer.get().strip(),self.customer_phone.get().strip(),payment_type,total,received,subtotal,discount))
            bid=cur.lastrowid
            if received>0:self.db.conn.execute('INSERT INTO collections(bill_id,created,amount) VALUES(?,?,?)',(bid,now.isoformat(timespec='seconds'),received))
            for x in self.cart:
                self.db.conn.execute('INSERT INTO bill_lines(bill_id,item_name,qty,unit,purchase,sale,total) VALUES(?,?,?,?,?,?,?)',(bid,x['name'],x['qty'],x['unit'],x['purchase'],x['sale'],x['total']))
                self.db.conn.execute('UPDATE items SET stock=stock-? WHERE name=?',(x['qty'],x['name']))
            self.db.conn.commit(); self.print_receipt(bid)
            self.cart=[]; self.refresh_cart(); self.customer.set(''); self.customer_phone.set('')
            self.payment.set('Cash'); self.bill_discount.set('0'); self.bill_received.set('0')
            self.refresh_all(); messagebox.showinfo('Bill Saved',f'Bill {billno} saved successfully.\nReceived: PKR {received:,.2f}\nBalance Due: PKR {balance:,.2f}')
        except Exception as e:self.db.conn.rollback(); messagebox.showerror('Save Failed',str(e))

    def receipt_text(self,bid):
        b=self.db.conn.execute('SELECT * FROM bills WHERE id=?',(bid,)).fetchone(); lines=self.db.conn.execute('SELECT * FROM bill_lines WHERE bill_id=?',(bid,)).fetchall()
        width=42; out=[APP_NAME.center(width),STORE_ADDRESS.center(width),('Phone: '+STORE_PHONE).center(width),'-'*width,f"Bill: {b['bill_no']}",f"Date: {b['created']}",f"Customer: {b['customer'] or 'Walk-in'}",f"Phone: {b['phone'] or '-'}",'-'*width,f"{'Item':<18}{'Qty':>6}{'Rate':>8}{'Total':>10}"]
        for x in lines:
            nm=x['item_name'][:18]; out.append(f"{nm:<18}{x['qty']:>6g}{x['sale']:>8.2f}{x['total']:>10.2f}")
        subtotal=b['subtotal'] if 'subtotal' in b.keys() else b['total']; discount=b['discount'] if 'discount' in b.keys() else 0
        out += ['-'*width,f"Subtotal: PKR {subtotal:,.2f}",f"Discount: PKR {discount:,.2f}",f"GRAND TOTAL: PKR {b['total']:,.2f}",f"Payment: {b['payment_type']}",f"Received: PKR {b['received']:,.2f}",f"Balance: PKR {b['total']-b['received']:,.2f}",'-'*width,'Thank You!'.center(width),'']
        return '\n'.join(out)

    def print_receipt(self,bid):
        path=data_dir()/f"Receipt_{bid}.txt"; path.write_text(self.receipt_text(bid),encoding='utf-8')
        if messagebox.askyesno('Print Receipt','Bill saved. Send receipt to the default printer now?'):
            try: os.startfile(str(path),'print')
            except Exception: messagebox.showinfo('Receipt Ready',f'Receipt file saved at:\n{path}')
        if messagebox.askyesno('Save PDF','Would you also like to save this bill as a PDF?'):
            self.save_bill_pdf(bid)

    def build_history(self):
        bar=ttk.Frame(self.history_tab); bar.pack(fill='x')
        ttk.Label(bar,text='Search bill / customer / phone / date:').pack(side='left',padx=(2,5))
        self.history_search=tk.StringVar()
        search=ttk.Entry(bar,textvariable=self.history_search,width=30); search.pack(side='left',padx=4)
        self.history_search.trace_add('write',lambda *_:self.refresh_history())
        ttk.Button(bar,text='Clear',command=lambda:self.history_search.set('')).pack(side='left',padx=3)
        ttk.Button(bar,text='Refresh',command=self.refresh_history).pack(side='left',padx=3)
        ttk.Button(bar,text='Print Selected Bill',command=self.print_selected_bill).pack(side='left',padx=6)
        ttk.Button(bar,text='Receive Payment',command=self.receive_payment).pack(side='left',padx=6)
        self.history_tree=self.tree(self.history_tab,('bill','date','customer','type','total','received','balance'),('Bill No.','Date','Customer','Payment','Total','Received','Balance'),[180,180,160,90,120,120,120])

    def refresh_history(self):
        if not hasattr(self,'history_tree'):return
        self.history_tree.delete(*self.history_tree.get_children())
        term=self.history_search.get().strip().casefold() if hasattr(self,'history_search') else ''
        for b in self.db.conn.execute('SELECT * FROM bills ORDER BY id DESC'):
            searchable=' '.join(str(b[k] or '') for k in ('bill_no','created','customer','phone','payment_type')).casefold()
            if term and term not in searchable: continue
            self.history_tree.insert('','end',iid=str(b['id']),values=(b['bill_no'],b['created'],b['customer'],b['payment_type'],f"{b['total']:.2f}",f"{b['received']:.2f}",f"{b['total']-b['received']:.2f}"))

    def print_selected_bill(self):
        sel=self.history_tree.selection()
        if not sel:return messagebox.showwarning('Select Bill','Select a bill first.')
        self.print_receipt(int(sel[0]))

    def receive_payment(self):
        sel=self.history_tree.selection()
        if not sel:return messagebox.showwarning('Select Bill','Select a bill first.')
        bid=int(sel[0]); b=self.db.conn.execute('SELECT * FROM bills WHERE id=?',(bid,)).fetchone(); balance=b['total']-b['received']
        if balance<=0:return messagebox.showinfo('Paid','This bill is already fully paid.')
        amount=simpledialog.askfloat('Receive Payment',f"Outstanding balance: PKR {balance:.2f}\nAmount received:",minvalue=0.01,maxvalue=balance)
        if amount is None:return
        now=datetime.now().isoformat(timespec='seconds')
        self.db.conn.execute('UPDATE bills SET received=received+? WHERE id=?',(amount,bid))
        self.db.conn.execute('INSERT INTO collections(bill_id,created,amount) VALUES(?,?,?)',(bid,now,amount))
        self.db.conn.commit(); self.refresh_all()

    def build_daily(self):
        bar=ttk.Frame(self.daily_tab); bar.pack(fill='x')
        self.daily_date=tk.StringVar(value=date.today().isoformat()); self.report_period=tk.StringVar(value='Daily')
        ttk.Label(bar,text='Report').pack(side='left'); ttk.Combobox(bar,textvariable=self.report_period,values=['Daily','Weekly','Monthly'],state='readonly',width=10).pack(side='left',padx=5)
        ttk.Label(bar,text='Date (YYYY-MM-DD)').pack(side='left'); ttk.Entry(bar,textvariable=self.daily_date,width=16).pack(side='left',padx=5)
        ttk.Button(bar,text='Show Report',command=self.refresh_daily).pack(side='left',padx=5)
        self.daily_text=ttk.Label(self.daily_tab,text='',font=('Segoe UI',13),justify='left'); self.daily_text.pack(anchor='w',pady=12)
        ttk.Label(self.daily_tab,text='Sales Chart',font=('Segoe UI',11,'bold')).pack(anchor='w')
        self.sales_chart=tk.Canvas(self.daily_tab,height=210,bg='white',highlightthickness=1,highlightbackground='#e5b4b4')
        self.sales_chart.pack(fill='x',expand=False,pady=5)

    def refresh_daily(self):
        try: datetime.strptime(self.daily_date.get(),'%Y-%m-%d')
        except ValueError:return messagebox.showerror('Invalid Date','Use YYYY-MM-DD format.')
        chosen=datetime.strptime(self.daily_date.get(),'%Y-%m-%d').date(); period=self.report_period.get()
        if period=='Weekly': start=chosen.replace(day=chosen.day)-__import__('datetime').timedelta(days=chosen.weekday()); end=start+__import__('datetime').timedelta(days=6)
        elif period=='Monthly': start=chosen.replace(day=1); end=(chosen.replace(day=28)+__import__('datetime').timedelta(days=4)).replace(day=1)-__import__('datetime').timedelta(days=1)
        else: start=end=chosen
        rows=self.db.conn.execute("SELECT * FROM bills WHERE substr(created,1,10)>=? AND substr(created,1,10)<=?",(start.isoformat(),end.isoformat())).fetchall()
        total=sum(r['total'] for r in rows); cash=sum(r['total'] for r in rows if r['payment_type']=='Cash'); credit=sum(r['total'] for r in rows if r['payment_type']=='Credit'); received=sum(r['received'] for r in rows); balance=sum(r['total']-r['received'] for r in rows)
        collected=self.db.conn.execute('SELECT COALESCE(SUM(amount),0) n FROM collections WHERE substr(created,1,10)>=? AND substr(created,1,10)<=?',(start.isoformat(),end.isoformat())).fetchone()['n']
        purchases=self.db.conn.execute('SELECT COALESCE(SUM(total),0) n FROM purchases WHERE substr(created,1,10)>=? AND substr(created,1,10)<=?',(start.isoformat(),end.isoformat())).fetchone()['n']
        expenses=self.db.conn.execute('SELECT COALESCE(SUM(amount),0) n FROM expenses WHERE substr(created,1,10)>=? AND substr(created,1,10)<=?',(start.isoformat(),end.isoformat())).fetchone()['n']
        self.daily_text.config(text=f"{period} Report: {start} to {end}\nNumber of Bills: {len(rows)}\nTotal Sales: PKR {total:,.2f}\nCash Sales: PKR {cash:,.2f}\nCredit Sales: PKR {credit:,.2f}\nAmount Collected: PKR {collected:,.2f}\nOutstanding Credit: PKR {balance:,.2f}\nPurchases Recorded: PKR {purchases:,.2f}\nExpenses: PKR {expenses:,.2f}\n\nNet cash movement (collections - purchases - expenses): PKR {collected-purchases-expenses:,.2f}\nFor actual net profit, use the Private Profit Report; it calculates sold-item margin minus recorded expenses.")
        daily_rows=self.db.conn.execute('SELECT substr(created,1,10) day,COALESCE(SUM(total),0) sales FROM bills WHERE substr(created,1,10)>=? AND substr(created,1,10)<=? GROUP BY substr(created,1,10) ORDER BY day',(start.isoformat(),end.isoformat())).fetchall()
        self.draw_bar_chart(self.sales_chart,[(r['day'][5:],float(r['sales'])) for r in daily_rows],'Daily Sales (PKR)')

    def build_profit(self):
        bar=ttk.Frame(self.profit_tab); bar.pack(fill='x')
        self.profit_from=tk.StringVar(value=date.today().isoformat()); self.profit_to=tk.StringVar(value=date.today().isoformat())
        ttk.Label(bar,text='From').pack(side='left'); ttk.Entry(bar,textvariable=self.profit_from,width=14).pack(side='left',padx=4)
        ttk.Label(bar,text='To').pack(side='left'); ttk.Entry(bar,textvariable=self.profit_to,width=14).pack(side='left',padx=4)
        ttk.Button(bar,text='Unlock & View Profit',command=self.show_profit).pack(side='left',padx=6)
        ttk.Button(bar,text='Change Profit Password',command=self.change_password).pack(side='left',padx=6)
        self.profit_text=ttk.Label(self.profit_tab,text='Private report. Password required.',font=('Segoe UI',13),justify='left'); self.profit_text.pack(anchor='w',pady=12)
        ttk.Label(self.profit_tab,text='Private Profit Chart (shown after password verification)',font=('Segoe UI',11,'bold')).pack(anchor='w')
        self.profit_chart=tk.Canvas(self.profit_tab,height=190,bg='white',highlightthickness=1,highlightbackground='#e5b4b4')
        self.profit_chart.pack(fill='x',pady=5)
        ttk.Label(self.profit_tab,text='Profit is calculated from the purchase and sale prices saved on each bill line.',foreground='#555').pack(anchor='w')

    def first_password_setup(self):
        messagebox.showinfo('Private Profit Report','Create a password for your private profit report. This password is not shown on bills or ordinary reports.')
        while True:
            p=simpledialog.askstring('Set Profit Password','Create a password (at least 6 characters):',show='*',parent=self)
            if p is None: return
            if len(p)<6: messagebox.showwarning('Password Too Short','Use at least 6 characters.'); continue
            q=simpledialog.askstring('Confirm Password','Enter the same password again:',show='*',parent=self)
            if p==q:self.db.set_profit_password(p); messagebox.showinfo('Password Set','Private profit report password created.'); return
            messagebox.showerror('Password Mismatch','The passwords did not match.')

    def change_password(self):
        old=simpledialog.askstring('Verify Password','Enter current profit password:',show='*',parent=self)
        if old is None:return
        if not self.db.verify_profit_password(old):return messagebox.showerror('Incorrect Password','Password is incorrect.')
        new=simpledialog.askstring('New Password','Enter new password (at least 6 characters):',show='*',parent=self)
        if new and len(new)>=6:
            self.db.set_profit_password(new); messagebox.showinfo('Updated','Profit password changed.')
        elif new is not None:messagebox.showwarning('Password Too Short','Use at least 6 characters.')

    def show_profit(self):
        p=simpledialog.askstring('Private Profit Report','Enter profit report password:',show='*',parent=self)
        if p is None:return
        if not self.db.verify_profit_password(p):return messagebox.showerror('Access Denied','Incorrect password.')
        try:
            start=datetime.strptime(self.profit_from.get(),'%Y-%m-%d').date(); end=datetime.strptime(self.profit_to.get(),'%Y-%m-%d').date()
            if end<start:raise ValueError
        except ValueError:return messagebox.showerror('Invalid Dates','Enter valid dates in YYYY-MM-DD format; end date must not be before start date.')
        rows=self.db.conn.execute('''SELECT bl.*,b.created FROM bill_lines bl JOIN bills b ON b.id=bl.bill_id WHERE substr(b.created,1,10)>=? AND substr(b.created,1,10)<=?''',(start.isoformat(),end.isoformat())).fetchall()
        gross_sales=sum(r['total'] for r in rows)
        discounts=self.db.conn.execute('SELECT COALESCE(SUM(discount),0) n FROM bills WHERE substr(created,1,10)>=? AND substr(created,1,10)<=?',(start.isoformat(),end.isoformat())).fetchone()['n']
        sales=gross_sales-discounts; cost=sum(r['purchase']*r['qty'] for r in rows); profit=sales-cost
        expenses=self.db.conn.execute('SELECT COALESCE(SUM(amount),0) n FROM expenses WHERE substr(created,1,10)>=? AND substr(created,1,10)<=?',(start.isoformat(),end.isoformat())).fetchone()['n']
        self.profit_text.config(text=f"PRIVATE PROFIT REPORT\nPeriod: {start} to {end}\nItems Sold: {sum(r['qty'] for r in rows):,.2f}\nSales: PKR {sales:,.2f}\nCost of Goods Sold: PKR {cost:,.2f}\nGross Profit: PKR {profit:,.2f}\nRecorded Expenses: PKR {expenses:,.2f}\nNET PROFIT (before unrecorded overheads): PKR {profit-expenses:,.2f}\n\nThis report is visible only after password verification.")
        self.draw_bar_chart(self.profit_chart,[('Gross Profit',profit),('Expenses',expenses),('Net Profit',profit-expenses)],'Private Profit (PKR)')

    def auto_backup(self):
        """Create a daily SQLite-consistent backup without touching the live database."""
        try:
            folder=data_dir()/'Backups'; folder.mkdir(parents=True,exist_ok=True)
            today=date.today().strftime('%Y%m%d')
            target=folder/f'store_{today}.db'
            if not target.exists():
                dest=sqlite3.connect(target)
                self.db.conn.backup(dest)
                dest.close()
            backups=sorted(folder.glob('store_*.db'),key=lambda x:x.stat().st_mtime,reverse=True)
            for old in backups[30:]: old.unlink(missing_ok=True)
        except Exception:
            pass

    def build_suppliers(self):
        form=ttk.LabelFrame(self.supplier_tab,text='Supplier Profile / Opening Balance',padding=9); form.pack(fill='x')
        self.sup_name=tk.StringVar(); self.sup_phone=tk.StringVar(); self.sup_open=tk.StringVar(value='0')
        for col,(label,var) in enumerate([('Supplier Name',self.sup_name),('Phone',self.sup_phone),('Opening Balance (PKR)',self.sup_open)]):
            ttk.Label(form,text=label).grid(row=0,column=col,sticky='w',padx=4); ttk.Entry(form,textvariable=var,width=24).grid(row=1,column=col,padx=4,pady=4)
        ttk.Button(form,text='Save Supplier',command=self.save_supplier).grid(row=1,column=3,padx=8)
        bar=ttk.Frame(self.supplier_tab); bar.pack(fill='x',pady=6)
        ttk.Button(bar,text='Record Payment to Selected Supplier',command=self.pay_supplier).pack(side='left',padx=4)
        ttk.Button(bar,text='Refresh',command=self.refresh_suppliers).pack(side='left',padx=4)
        ttk.Button(bar,text='Supplier Statement',command=self.supplier_statement).pack(side='left',padx=4)
        self.supplier_tree=self.tree(self.supplier_tab,('name','phone','opening','purchases','paid','balance'),('Supplier','Phone','Opening','Purchases','Paid','Balance Due'),[220,140,130,130,130,140])

    def save_supplier(self):
        name=self.sup_name.get().strip()
        if not name: return messagebox.showwarning('Supplier Name','Enter supplier name.')
        try: opening=float(self.sup_open.get() or 0)
        except ValueError: return messagebox.showerror('Invalid Amount','Opening balance must be a number.')
        if opening<0: return messagebox.showerror('Invalid Amount','Opening balance cannot be negative.')
        self.db.conn.execute('INSERT INTO suppliers(name,phone,opening_balance) VALUES(?,?,?) ON CONFLICT(name) DO UPDATE SET phone=excluded.phone,opening_balance=excluded.opening_balance',(name,self.sup_phone.get().strip(),opening)); self.db.conn.commit()
        self.sup_name.set(''); self.sup_phone.set(''); self.sup_open.set('0'); self.refresh_suppliers()
        messagebox.showinfo('Saved','Supplier account saved.')

    def refresh_suppliers(self):
        if not hasattr(self,'supplier_tree'): return
        self.supplier_tree.delete(*self.supplier_tree.get_children())
        names={r['name'] for r in self.db.conn.execute('SELECT name FROM suppliers')}
        names.update(r['supplier'] for r in self.db.conn.execute("SELECT DISTINCT supplier FROM purchases WHERE TRIM(COALESCE(supplier,''))<>''"))
        for name in sorted(names):
            sup=self.db.conn.execute('SELECT * FROM suppliers WHERE name=?',(name,)).fetchone()
            opening=float(sup['opening_balance']) if sup else 0.0
            phone=sup['phone'] if sup else ''
            bought=self.db.conn.execute('SELECT COALESCE(SUM(total),0) n FROM purchases WHERE supplier=?',(name,)).fetchone()['n']
            paid=self.db.conn.execute('SELECT COALESCE(SUM(amount),0) n FROM supplier_payments WHERE supplier=?',(name,)).fetchone()['n']
            balance=opening+bought-paid
            self.supplier_tree.insert('','end',iid=name,values=(name,phone,f'{opening:,.2f}',f'{bought:,.2f}',f'{paid:,.2f}',f'{balance:,.2f}'))

    def supplier_statement(self):
        sel=self.supplier_tree.selection()
        if not sel:return messagebox.showwarning('Select Supplier','Select a supplier first.')
        name=sel[0]; win=tk.Toplevel(self); win.title(f'Supplier Statement - {name}'); win.geometry('850x430')
        ttk.Label(win,text=f'Supplier Ledger: {name}',font=('Segoe UI',13,'bold')).pack(anchor='w',padx=10,pady=8)
        tree=self.tree(win,('date','type','details','debit','credit','balance'),('Date','Type','Details','Purchase / Debit','Payment / Credit','Balance'),[155,100,230,120,120,120])
        opening=self.db.conn.execute('SELECT opening_balance FROM suppliers WHERE name=?',(name,)).fetchone()
        balance=float(opening['opening_balance']) if opening else 0
        if balance: tree.insert('','end',values=('-', 'Opening','Opening balance',f'{balance:,.2f}','-',f'{balance:,.2f}'))
        entries=[]
        entries += [(r['created'],'Purchase',f"{r['item_name']} ({r['qty']:g} {r['unit']})",float(r['total']),0) for r in self.db.conn.execute('SELECT * FROM purchases WHERE supplier=?',(name,))]
        entries += [(r['created'],'Payment',r['note'] or 'Supplier payment',0,float(r['amount'])) for r in self.db.conn.execute('SELECT * FROM supplier_payments WHERE supplier=?',(name,))]
        for created,kind,details,debit,credit in sorted(entries,key=lambda x:x[0]):
            balance+=debit-credit; tree.insert('','end',values=(created,kind,details,f'{debit:,.2f}' if debit else '-',f'{credit:,.2f}' if credit else '-',f'{balance:,.2f}'))
        ttk.Label(win,text=f'Current balance due: PKR {balance:,.2f}',font=('Segoe UI',11,'bold')).pack(anchor='e',padx=12,pady=8)

    def pay_supplier(self):
        sel=self.supplier_tree.selection()
        if not sel: return messagebox.showwarning('Select Supplier','Select a supplier first.')
        name=sel[0]
        row=self.db.conn.execute('SELECT opening_balance FROM suppliers WHERE name=?',(name,)).fetchone()
        opening=float(row['opening_balance']) if row else 0
        bought=self.db.conn.execute('SELECT COALESCE(SUM(total),0) n FROM purchases WHERE supplier=?',(name,)).fetchone()['n']
        paid=self.db.conn.execute('SELECT COALESCE(SUM(amount),0) n FROM supplier_payments WHERE supplier=?',(name,)).fetchone()['n']
        balance=opening+bought-paid
        amount=simpledialog.askfloat('Supplier Payment',f'{name}\nCurrent balance due: PKR {balance:,.2f}\nPayment amount:',minvalue=0.01,parent=self)
        if amount is None: return
        if amount>balance: return messagebox.showerror('Too Much','Payment cannot exceed the current balance due.')
        self.db.conn.execute('INSERT INTO supplier_payments(supplier,created,amount,note) VALUES(?,?,?,?)',(name,datetime.now().isoformat(timespec='seconds'),amount,'Supplier payment')); self.db.conn.commit(); self.refresh_suppliers()
        messagebox.showinfo('Payment Saved',f'PKR {amount:,.2f} payment recorded for {name}.')

    def build_customers(self):
        ttk.Label(self.customer_tab,text='Customer Credit / Outstanding Accounts',font=('Segoe UI',12,'bold')).pack(anchor='w',pady=5)
        bar=ttk.Frame(self.customer_tab); bar.pack(fill='x')
        ttk.Label(bar,text='Search customer / phone:').pack(side='left',padx=(4,2))
        self.customer_search=tk.StringVar()
        ttk.Entry(bar,textvariable=self.customer_search,width=26).pack(side='left',padx=4)
        self.customer_search.trace_add('write',lambda *_:self.refresh_customers())
        ttk.Button(bar,text='Clear Search',command=lambda:self.customer_search.set('')).pack(side='left',padx=3)
        ttk.Button(bar,text='Receive Payment from Selected Customer',command=self.receive_customer_payment).pack(side='left',padx=4)
        ttk.Button(bar,text='Refresh',command=self.refresh_customers).pack(side='left',padx=4)
        ttk.Button(bar,text='Customer Statement',command=self.customer_statement).pack(side='left',padx=4)
        self.customer_tree=self.tree(self.customer_tab,('customer','phone','bills','total','received','balance'),('Customer','Phone','Bills','Total Credit','Received','Balance Due'),[220,150,90,140,140,140])

    def refresh_customers(self):
        if not hasattr(self,'customer_tree'): return
        self.customer_tree.delete(*self.customer_tree.get_children())
        term=self.customer_search.get().strip().casefold() if hasattr(self,'customer_search') else ''
        rows=self.db.conn.execute("SELECT customer,phone,COUNT(*) bills,SUM(total) total,SUM(received) received FROM bills WHERE payment_type='Credit' GROUP BY customer,phone ORDER BY customer").fetchall()
        visible_index=0
        for r in rows:
            customer=r['customer'] or 'Walk-in'; phone=r['phone'] or ''
            if term and term not in customer.casefold() and term not in phone.casefold():
                continue
            balance=float(r['total'] or 0)-float(r['received'] or 0)
            self.customer_tree.insert('','end',iid=str(visible_index),values=(customer,phone,r['bills'],f"{r['total'] or 0:,.2f}",f"{r['received'] or 0:,.2f}",f'{balance:,.2f}'),tags=(customer,phone))
            visible_index+=1

    def customer_statement(self):
        sel=self.customer_tree.selection()
        if not sel:return messagebox.showwarning('Select Customer','Select a customer first.')
        vals=self.customer_tree.item(sel[0],'values'); customer,phone=vals[0],vals[1]
        name_key='' if customer=='Walk-in' else customer
        win=tk.Toplevel(self); win.title(f'Customer Statement - {customer}'); win.geometry('850x430')
        ttk.Label(win,text=f'Customer Ledger: {customer}  |  {phone}',font=('Segoe UI',13,'bold')).pack(anchor='w',padx=10,pady=8)
        tree=self.tree(win,('date','bill','type','total','received','balance'),('Date','Bill No.','Payment Type','Bill Total','Received','Balance'),[155,170,110,120,120,120])
        rows=self.db.conn.execute("SELECT * FROM bills WHERE COALESCE(customer,'')=? AND COALESCE(phone,'')=? ORDER BY id",(name_key,phone)).fetchall()
        balance=0
        for b in rows:
            due=float(b['total'])-float(b['received']); balance+=due
            tree.insert('','end',values=(b['created'],b['bill_no'],b['payment_type'],f"{b['total']:,.2f}",f"{b['received']:,.2f}",f"{due:,.2f}"))
        ttk.Label(win,text=f'Total outstanding: PKR {balance:,.2f}',font=('Segoe UI',11,'bold')).pack(anchor='e',padx=12,pady=8)

    def receive_customer_payment(self):
        sel=self.customer_tree.selection()
        if not sel: return messagebox.showwarning('Select Customer','Select a customer first.')
        vals=self.customer_tree.item(sel[0],'values'); customer,phone=vals[0],vals[1]
        bills=self.db.conn.execute("SELECT * FROM bills WHERE payment_type='Credit' AND COALESCE(customer,'')=? AND COALESCE(phone,'')=? AND total>received ORDER BY id",(customer if customer!='Walk-in' else '',phone)).fetchall()
        balance=sum(b['total']-b['received'] for b in bills)
        amount=simpledialog.askfloat('Customer Collection',f'{customer}\nOutstanding: PKR {balance:,.2f}\nAmount received:',minvalue=0.01,maxvalue=balance,parent=self)
        if amount is None: return
        remaining=amount; now=datetime.now().isoformat(timespec='seconds')
        for b in bills:
            due=b['total']-b['received']; part=min(due,remaining)
            if part>0:
                self.db.conn.execute('UPDATE bills SET received=received+? WHERE id=?',(part,b['id']))
                self.db.conn.execute('INSERT INTO collections(bill_id,created,amount) VALUES(?,?,?)',(b['id'],now,part)); remaining-=part
            if remaining<=0: break
        self.db.conn.commit(); self.refresh_all(); self.refresh_customers(); messagebox.showinfo('Received','Customer payment recorded.')

    def build_backup(self):
        ttk.Label(self.backup_tab,text='Automatic backup: one backup per day; keeps the latest 30 files.',font=('Segoe UI',11,'bold')).pack(anchor='w',pady=8)
        ttk.Button(self.backup_tab,text='Create Backup Now',command=self.manual_backup).pack(anchor='w',pady=6)
        ttk.Button(self.backup_tab,text='Export All Data to Excel',command=self.export_excel).pack(anchor='w',pady=6)
        ttk.Button(self.backup_tab,text='Restore Backup',command=self.restore_backup).pack(anchor='w',pady=6)
        ttk.Label(self.backup_tab,text='Restore replaces current records. A safety copy is created first.',foreground='#991b1b').pack(anchor='w',pady=8)

    def export_excel(self):
        # Export readable copies of store records; never modify the live database.
        try:
            from openpyxl import Workbook
            from openpyxl.styles import Font, PatternFill, Alignment
            from openpyxl.utils import get_column_letter
            target=filedialog.asksaveasfilename(title='Save Complete Store Excel Report',defaultextension='.xlsx',initialfile=f'KamalHardware_Report_{datetime.now():%Y%m%d_%H%M}.xlsx',filetypes=[('Excel Workbook','*.xlsx')])
            if not target:return
            wb=Workbook(); wb.remove(wb.active)
            sheets=[
                ('Items','SELECT id,name,item_code,category,unit,purchase,sale,stock,max_stock FROM items ORDER BY name'),
                ('Bills','SELECT id,bill_no,created,customer,phone,payment_type,subtotal,discount,total,received,(total-received) AS balance FROM bills ORDER BY id'),
                ('Bill Items','SELECT bl.id,b.bill_no,b.created,b.customer,bl.item_name,bl.qty,bl.unit,bl.purchase,bl.sale,bl.total FROM bill_lines bl LEFT JOIN bills b ON b.id=bl.bill_id ORDER BY bl.id'),
                ('Purchases','SELECT id,created,supplier,item_name,qty,unit,unit_cost,total FROM purchases ORDER BY id'),
                ('Expenses','SELECT id,created,category,note,amount FROM expenses ORDER BY id'),
                ('Supplier Payments','SELECT id,supplier,created,amount,note FROM supplier_payments ORDER BY id'),
                ('Collections','SELECT id,bill_id,created,amount FROM collections ORDER BY id'),
            ]
            for title,sql in sheets:
                ws=wb.create_sheet(title)
                cur=self.db.conn.execute(sql)
                headers=[d[0] for d in cur.description]
                ws.append(headers)
                for row in cur.fetchall(): ws.append([row[h] for h in headers])
                ws.freeze_panes='A2'; ws.auto_filter.ref=ws.dimensions
                for cell in ws[1]:
                    cell.font=Font(bold=True,color='FFFFFF'); cell.fill=PatternFill('solid',fgColor='B91C1C'); cell.alignment=Alignment(horizontal='center')
                for col in ws.columns:
                    letter=get_column_letter(col[0].column)
                    width=min(34,max(12,max((len(str(c.value or '')) for c in col),default=10)+2))
                    ws.column_dimensions[letter].width=width
            # Supplier balances
            ws=wb.create_sheet('Supplier Balances'); ws.append(['Supplier','Phone','Opening Balance','Purchases','Paid','Balance Due'])
            for sup in self.db.conn.execute('SELECT * FROM suppliers ORDER BY name'):
                bought=self.db.conn.execute('SELECT COALESCE(SUM(total),0) n FROM purchases WHERE supplier=?',(sup['name'],)).fetchone()['n']
                paid=self.db.conn.execute('SELECT COALESCE(SUM(amount),0) n FROM supplier_payments WHERE supplier=?',(sup['name'],)).fetchone()['n']
                ws.append([sup['name'],sup['phone'],sup['opening_balance'],bought,paid,sup['opening_balance']+bought-paid])
            # Customer credit balances
            ws=wb.create_sheet('Customer Balances'); ws.append(['Customer','Phone','Bills','Total Credit','Received','Balance Due'])
            rows=self.db.conn.execute("SELECT customer,phone,COUNT(*) bills,SUM(total) total,SUM(received) received FROM bills WHERE payment_type='Credit' GROUP BY customer,phone ORDER BY customer").fetchall()
            for r in rows: ws.append([r['customer'],r['phone'],r['bills'],r['total'] or 0,r['received'] or 0,(r['total'] or 0)-(r['received'] or 0)])
            for ws in wb.worksheets:
                ws.freeze_panes='A2'; ws.auto_filter.ref=ws.dimensions
                for cell in ws[1]:
                    cell.font=Font(bold=True,color='FFFFFF'); cell.fill=PatternFill('solid',fgColor='B91C1C')
                for col in ws.columns:
                    letter=get_column_letter(col[0].column)
                    width=min(34,max(12,max((len(str(c.value or '')) for c in col),default=10)+2))
                    ws.column_dimensions[letter].width=width
            wb.save(target)
            messagebox.showinfo('Excel Export Complete',f'All available store records exported successfully:\n{target}')
        except ImportError:
            messagebox.showerror('Excel Feature Missing','Excel export library is not installed. Please rebuild the Windows app.')
        except Exception as e:
            messagebox.showerror('Excel Export Failed',str(e))

    def manual_backup(self):
        folder=filedialog.askdirectory(title='Choose backup folder')
        if not folder:return
        try:
            dest=sqlite3.connect(str(Path(folder)/f'KamalHardware_backup_{datetime.now():%Y%m%d_%H%M%S}.db'))
            self.db.conn.backup(dest); dest.close()
            messagebox.showinfo('Backup Complete','Your database backup was saved successfully.')
        except Exception as e: messagebox.showerror('Backup Failed',str(e))

    def restore_backup(self):
        src=filedialog.askopenfilename(title='Select a Kamal Hardware database backup',filetypes=[('SQLite database','*.db')])
        if not src:return
        if not messagebox.askyesno('Confirm Restore','This will replace the current store data. A safety backup will be made first. Continue?'):return
        try:
            folder=data_dir()/'Backups'; folder.mkdir(exist_ok=True)
            safety=folder/f'Before_Restore_{datetime.now():%Y%m%d_%H%M%S}.db'
            dest=sqlite3.connect(safety); self.db.conn.backup(dest); dest.close()
            incoming=sqlite3.connect(src)
            incoming.backup(self.db.conn); incoming.close()
            self.db.conn.commit(); self.db.setup(); self.refresh_all()
            messagebox.showinfo('Restore Complete','Backup restored. Your previous database is saved in the Backups folder.')
        except Exception as e: messagebox.showerror('Restore Failed',str(e))

    def build_purchases(self):
        form=ttk.LabelFrame(self.purchase_tab,text='Record Stock Purchase',padding=9); form.pack(fill='x')
        self.p_item=tk.StringVar(); self.p_qty=tk.StringVar(value='1'); self.p_cost=tk.StringVar(value='0'); self.p_supplier=tk.StringVar()
        ttk.Label(form,text='Item').grid(row=0,column=0); self.p_combo=ttk.Combobox(form,textvariable=self.p_item,state='readonly',width=25); self.p_combo.grid(row=1,column=0,padx=4)
        ttk.Label(form,text='Quantity').grid(row=0,column=1); ttk.Entry(form,textvariable=self.p_qty,width=12).grid(row=1,column=1,padx=4)
        ttk.Label(form,text='Unit Cost').grid(row=0,column=2); ttk.Entry(form,textvariable=self.p_cost,width=12).grid(row=1,column=2,padx=4)
        ttk.Label(form,text='Supplier').grid(row=0,column=3); ttk.Entry(form,textvariable=self.p_supplier,width=20).grid(row=1,column=3,padx=4)
        ttk.Button(form,text='Save Purchase & Add Stock',command=self.save_purchase).grid(row=1,column=4,padx=7)
        self.purchase_tree=self.tree(self.purchase_tab,('date','item','qty','cost','total','supplier'),('Date','Item','Quantity','Unit Cost','Total','Supplier'),[170,220,100,120,130,180],height=7)
        exp=ttk.LabelFrame(self.purchase_tab,text='Record Business Expense',padding=8); exp.pack(fill='x',pady=8)
        self.exp_category=tk.StringVar(value='Other'); self.exp_note=tk.StringVar(); self.exp_amount=tk.StringVar()
        ttk.Label(exp,text='Category').pack(side='left'); ttk.Entry(exp,textvariable=self.exp_category,width=15).pack(side='left',padx=4)
        ttk.Label(exp,text='Note').pack(side='left'); ttk.Entry(exp,textvariable=self.exp_note,width=28).pack(side='left',padx=4)
        ttk.Label(exp,text='Amount PKR').pack(side='left'); ttk.Entry(exp,textvariable=self.exp_amount,width=12).pack(side='left',padx=4)
        ttk.Button(exp,text='Save Expense',command=self.save_expense).pack(side='left',padx=5)

    def save_purchase(self):
        name=self.p_item.get()
        if not name:return messagebox.showwarning('Select Item','Choose an item first.')
        try: qty=float(self.p_qty.get()); cost=float(self.p_cost.get())
        except ValueError:return messagebox.showerror('Invalid Number','Quantity and unit cost must be numbers.')
        if qty<=0 or cost<0:return messagebox.showerror('Invalid Number','Quantity must be above zero and cost cannot be negative.')
        row=self.db.conn.execute('SELECT unit FROM items WHERE name=?',(name,)).fetchone()
        now=datetime.now().isoformat(timespec='seconds'); total=qty*cost
        supplier_name=self.p_supplier.get().strip()
        if supplier_name: self.db.conn.execute('INSERT OR IGNORE INTO suppliers(name) VALUES(?)',(supplier_name,))
        self.db.conn.execute('INSERT INTO purchases(created,supplier,item_name,qty,unit,unit_cost,total) VALUES(?,?,?,?,?,?,?)',(now,supplier_name,name,qty,row['unit'],cost,total))
        self.db.conn.execute('UPDATE items SET stock=stock+?,purchase=? WHERE name=?',(qty,cost,name))
        self.db.conn.execute('INSERT INTO stock_log(created,item_name,qty,note) VALUES(?,?,?,?)',(now,name,qty,'Purchase'))
        self.db.conn.commit(); self.p_qty.set('1'); self.p_supplier.set(''); self.refresh_all(); self.refresh_purchases()
        messagebox.showinfo('Purchase Saved',f'Purchase recorded: PKR {total:,.2f}. Stock updated.')

    def save_expense(self):
        try: amount=float(self.exp_amount.get())
        except ValueError:return messagebox.showerror('Invalid Amount','Enter a valid expense amount.')
        if amount<=0:return messagebox.showerror('Invalid Amount','Expense must be greater than zero.')
        self.db.conn.execute('INSERT INTO expenses(created,category,note,amount) VALUES(?,?,?,?)',(datetime.now().isoformat(timespec='seconds'),self.exp_category.get().strip() or 'Other',self.exp_note.get().strip(),amount)); self.db.conn.commit()
        self.exp_amount.set(''); self.exp_note.set(''); messagebox.showinfo('Expense Saved','Expense recorded successfully. It will be included in the private profit report.')

    def refresh_purchases(self):
        if not hasattr(self,'purchase_tree'):return
        self.purchase_tree.delete(*self.purchase_tree.get_children())
        for r in self.db.conn.execute('SELECT * FROM purchases ORDER BY id DESC LIMIT 300'):
            self.purchase_tree.insert('','end',values=(r['created'],r['item_name'],r['qty'],f"{r['unit_cost']:.2f}",f"{r['total']:.2f}",r['supplier']))
        if hasattr(self,'p_combo'):
            names=[r['name'] for r in self.db.conn.execute('SELECT name FROM items ORDER BY name')]; self.p_combo['values']=names
            if self.p_item.get() not in names:self.p_item.set(names[0] if names else '')

    def save_bill_pdf(self,bid):
        try:
            from reportlab.pdfgen import canvas
            target=filedialog.asksaveasfilename(title='Save Bill as PDF',defaultextension='.pdf',initialfile=f'Bill_{bid}.pdf',filetypes=[('PDF file','*.pdf')])
            if not target:return
            lines=self.receipt_text(bid).splitlines(); page_w=226.8; page_h=max(300, len(lines)*13+36)
            c=canvas.Canvas(target,pagesize=(page_w,page_h)); y=page_h-22
            for i,line in enumerate(lines):
                c.setFont('Courier-Bold' if i==0 else 'Courier', 7.5)
                c.drawString(7,y,line[:42]); y-=13
            c.save(); messagebox.showinfo('PDF Saved',f'3.15-inch receipt PDF saved at:\n{target}')
        except ImportError: messagebox.showerror('PDF Feature Missing','PDF library is not installed in this build. Please rebuild after installing reportlab.')
        except Exception as e: messagebox.showerror('PDF Failed',str(e))

    def refresh_all(self):
        self.refresh_items(); self.refresh_history(); self.refresh_daily(); self.refresh_dashboard(); self.refresh_purchases(); self.refresh_suppliers(); self.refresh_customers()
        if hasattr(self,'bill_item_combo'):
            names=[r['name'] for r in self.db.conn.execute('SELECT name FROM items ORDER BY name')]; self.bill_item_combo['values']=names
            if self.bill_item.get() not in names:self.bill_item.set(names[0] if names else '')

    def refresh_items(self):
        if not hasattr(self,'items_tree'): return
        self.items_tree.delete(*self.items_tree.get_children())
        rows=self.db.conn.execute('SELECT * FROM items ORDER BY name').fetchall()
        term=self.item_search.get().strip().casefold() if hasattr(self,'item_search') else ''
        mode=self.stock_filter.get() if hasattr(self,'stock_filter') else 'All'
        threshold=float(self.db.setting('low_stock_level') or 5)
        shown=0
        for r in rows:
            searchable=' '.join([str(r['name']),str(r['item_code'] or ''),str(r['category'] or ''),str(r['unit'])]).casefold()
            if term and term not in searchable: continue
            if mode=='Low' and not (0 < r['stock'] <= threshold): continue
            if mode=='Out' and r['stock']>0: continue
            if mode=='Over' and (not r['max_stock'] or r['stock']<=r['max_stock']): continue
            self.items_tree.insert('','end',values=(r['name'],r['item_code'] or '',r['category'] or 'General',r['unit'],f"{r['purchase']:.2f}",f"{r['sale']:.2f}",f"{r['stock']:g}",f"{r['max_stock']:g}"))
            shown+=1
        if hasattr(self,'items_count'): self.items_count.config(text=f'{shown} / {len(rows)} items')

    def refresh_dashboard(self):
        if not hasattr(self,'dash_text'):return
        count=self.db.conn.execute('SELECT COUNT(*) n FROM items').fetchone()['n']; stock=self.db.conn.execute('SELECT COALESCE(SUM(stock),0) n FROM items').fetchone()['n']
        today=date.today().isoformat(); rows=self.db.conn.execute('SELECT * FROM bills WHERE substr(created,1,10)=?',(today,)).fetchall(); sales=sum(r['total'] for r in rows)
        stock_value=self.db.conn.execute('SELECT COALESCE(SUM(stock*purchase),0) n FROM items').fetchone()['n']
        low=self.db.conn.execute('SELECT name,stock FROM items WHERE stock<=? ORDER BY stock,name',(float(self.db.setting('low_stock_level') or 5),)).fetchall()
        lowtxt=', '.join(f"{r['name']} ({r['stock']:g})" for r in low) if low else 'None'
        collected=self.db.conn.execute("SELECT COALESCE(SUM(amount),0) n FROM collections WHERE substr(created,1,10)=?",(today,)).fetchone()['n']
        expenses=self.db.conn.execute("SELECT COALESCE(SUM(amount),0) n FROM expenses WHERE substr(created,1,10)=?",(today,)).fetchone()['n']
        due=self.db.conn.execute("SELECT COALESCE(SUM(total-received),0) n FROM bills WHERE payment_type='Credit'").fetchone()['n']
        self.dash_text.config(text=f"TODAY'S STORE OVERVIEW\nDate: {today}\nItems in Inventory: {count}\nTotal Stock Quantity: {stock:g}\nEstimated Stock Cost Value: PKR {stock_value:,.2f}\nToday's Bills: {len(rows)}\nToday's Sales: PKR {sales:,.2f}\nToday's Collections: PKR {collected:,.2f}\nToday's Expenses: PKR {expenses:,.2f}\nTotal Customer Credit Due: PKR {due:,.2f}\nLow / Out of Stock Items: {len(low)}\nLOW STOCK ALERT (threshold {self.db.setting('low_stock_level') or '5'}): {lowtxt}")

if __name__=='__main__':
    App().mainloop()
