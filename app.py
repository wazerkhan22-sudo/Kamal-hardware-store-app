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
        CREATE TABLE IF NOT EXISTS items(id INTEGER PRIMARY KEY, name TEXT UNIQUE NOT NULL, unit TEXT NOT NULL, purchase REAL NOT NULL DEFAULT 0, sale REAL NOT NULL DEFAULT 0, stock REAL NOT NULL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS bills(id INTEGER PRIMARY KEY, bill_no TEXT UNIQUE, created TEXT, customer TEXT, phone TEXT, payment_type TEXT, total REAL, received REAL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS bill_lines(id INTEGER PRIMARY KEY, bill_id INTEGER REFERENCES bills(id) ON DELETE CASCADE, item_name TEXT, qty REAL, unit TEXT, purchase REAL, sale REAL, total REAL);
        CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE IF NOT EXISTS stock_log(id INTEGER PRIMARY KEY, created TEXT, item_name TEXT, qty REAL, note TEXT);
        CREATE TABLE IF NOT EXISTS purchases(id INTEGER PRIMARY KEY, created TEXT, supplier TEXT, item_name TEXT, qty REAL, unit TEXT, unit_cost REAL, total REAL);
        CREATE TABLE IF NOT EXISTS expenses(id INTEGER PRIMARY KEY, created TEXT, category TEXT, note TEXT, amount REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS collections(id INTEGER PRIMARY KEY, bill_id INTEGER, created TEXT, amount REAL);
        ''')
        # Safe, additive migrations: existing rows and database path are preserved.
        cols={r['name'] for r in self.conn.execute('PRAGMA table_info(bills)')}
        if 'subtotal' not in cols:
            self.conn.execute('ALTER TABLE bills ADD COLUMN subtotal REAL NOT NULL DEFAULT 0')
            self.conn.execute('UPDATE bills SET subtotal=total WHERE subtotal=0')
        if 'discount' not in cols:
            self.conn.execute('ALTER TABLE bills ADD COLUMN discount REAL NOT NULL DEFAULT 0')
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
        self.purchase_tab = ttk.Frame(self.tabs, padding=12); self.backup_tab = ttk.Frame(self.tabs, padding=12)
        for frame, title in [(self.dashboard,'Dashboard'),(self.items_tab,'Items & Stock'),(self.bill_tab,'New Bill'),(self.history_tab,'Bill History'),(self.purchase_tab,'Purchases & Expenses'),(self.daily_tab,'Sales Reports'),(self.profit_tab,'Private Profit Report'),(self.backup_tab,'Backup & Restore')]: self.tabs.add(frame, text=title)
        self.build_dashboard(); self.build_items(); self.build_bill(); self.build_history(); self.build_daily(); self.build_profit(); self.build_purchases(); self.build_backup()

    def tree(self, parent, cols, headings, widths=None, height=12):
        wrap=ttk.Frame(parent); wrap.pack(fill='both', expand=True, pady=6)
        t=ttk.Treeview(wrap, columns=cols, show='headings', height=height)
        for i,col in enumerate(cols):
            t.heading(col,text=headings[i]); t.column(col,width=(widths[i] if widths else 120),anchor='w')
        sy=ttk.Scrollbar(wrap,orient='vertical',command=t.yview); t.configure(yscrollcommand=sy.set)
        t.pack(side='left',fill='both',expand=True); sy.pack(side='right',fill='y')
        return t

    def build_dashboard(self):
        ttk.Label(self.dashboard,text='Store Overview',font=('Segoe UI',16,'bold')).pack(anchor='w',pady=(0,12))
        self.dash_text=ttk.Label(self.dashboard,text='',font=('Segoe UI',13),justify='left'); self.dash_text.pack(anchor='w',pady=8)
        ttk.Button(self.dashboard,text='Refresh',command=self.refresh_all).pack(anchor='w',pady=8)
        ttk.Label(self.dashboard,text='Data is saved automatically on this computer.',foreground='#555').pack(anchor='w',pady=12)

    def build_items(self):
        form=ttk.LabelFrame(self.items_tab,text='Add / Edit Item',padding=10); form.pack(fill='x')
        self.item_name=tk.StringVar(); self.item_unit=tk.StringVar(value='PCS'); self.item_purchase=tk.StringVar(value='0'); self.item_sale=tk.StringVar(value='0'); self.item_stock=tk.StringVar(value='0')
        fields=[('Item Name',self.item_name),('Unit',self.item_unit),('Purchase Price',self.item_purchase),('Sale Price',self.item_sale),('Opening / Current Stock',self.item_stock)]
        for i,(label,var) in enumerate(fields):
            ttk.Label(form,text=label).grid(row=0,column=i,sticky='w',padx=4)
            if label=='Unit': w=ttk.Combobox(form,textvariable=var,values=['PCS','KG','Dozen','Meter','Foot'],width=12,state='readonly')
            else: w=ttk.Entry(form,textvariable=var,width=20)
            w.grid(row=1,column=i,padx=4,pady=5,sticky='ew')
        ttk.Button(form,text='Save Item',command=self.save_item).grid(row=1,column=5,padx=6)
        ttk.Button(form,text='Clear',command=self.clear_item_form).grid(row=1,column=6,padx=4)
        bar=ttk.Frame(self.items_tab); bar.pack(fill='x',pady=5)
        ttk.Label(bar,text='Search items:').pack(side='left',padx=(4,2))
        self.item_search=tk.StringVar()
        search_entry=ttk.Entry(bar,textvariable=self.item_search,width=28)
        search_entry.pack(side='left',padx=4)
        self.item_search.trace_add('write',lambda *_: self.refresh_items())
        ttk.Button(bar,text='Clear Search',command=lambda: self.item_search.set('')).pack(side='left',padx=3)
        self.item_count=ttk.Label(bar,text=''); self.item_count.pack(side='left',padx=10)
        ttk.Button(bar,text='Add Stock to Selected Item',command=self.add_stock).pack(side='left',padx=3)
        ttk.Button(bar,text='Delete Selected Item',command=self.delete_item).pack(side='left',padx=3)
        ttk.Button(bar,text='Import Old JSON Data',command=self.import_json).pack(side='right',padx=3)
        self.items_tree=self.tree(self.items_tab,('name','unit','purchase','sale','stock'),('Item','Unit','Purchase Price','Sale Price','Stock'),[260,100,150,150,130])
        self.items_tree.bind('<<TreeviewSelect>>',self.select_item)

    def clear_item_form(self):
        self.item_name.set(''); self.item_unit.set('PCS'); self.item_purchase.set('0'); self.item_sale.set('0'); self.item_stock.set('0')

    def save_item(self):
        name=self.item_name.get().strip()
        if not name: return messagebox.showwarning('Missing Information','Enter an item name.')
        try: purchase=float(self.item_purchase.get()); sale=float(self.item_sale.get()); stock=float(self.item_stock.get())
        except ValueError: return messagebox.showerror('Invalid Number','Prices and stock must be numbers.')
        if min(purchase,sale,stock)<0: return messagebox.showerror('Invalid Number','Values cannot be negative.')
        try:
            self.db.conn.execute('INSERT INTO items(name,unit,purchase,sale,stock) VALUES(?,?,?,?,?) ON CONFLICT(name) DO UPDATE SET unit=excluded.unit,purchase=excluded.purchase,sale=excluded.sale,stock=excluded.stock',(name,self.item_unit.get(),purchase,sale,stock)); self.db.conn.commit()
            self.clear_item_form(); self.refresh_all(); messagebox.showinfo('Saved','Item saved successfully.')
        except sqlite3.Error as e: messagebox.showerror('Database Error',str(e))

    def select_item(self,_=None):
        sel=self.items_tree.selection()
        if not sel:return
        vals=self.items_tree.item(sel[0],'values'); self.item_name.set(vals[0]); self.item_unit.set(vals[1]); self.item_purchase.set(vals[2]); self.item_sale.set(vals[3]); self.item_stock.set(vals[4])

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
        self.customer=tk.StringVar(); self.customer_phone=tk.StringVar(); self.payment=tk.StringVar(value='Cash'); self.bill_item=tk.StringVar(); self.bill_qty=tk.StringVar(value='1'); self.bill_discount=tk.StringVar(value='0')
        for label,var in [('Customer Name',self.customer),('Customer Phone',self.customer_phone)]:
            ttk.Label(top,text=label).pack(side='left',padx=(4,2)); ttk.Entry(top,textvariable=var,width=20).pack(side='left',padx=3)
        ttk.Label(top,text='Payment').pack(side='left',padx=(8,2)); ttk.Combobox(top,textvariable=self.payment,values=['Cash','Credit'],state='readonly',width=10).pack(side='left')
        ttk.Label(top,text='Discount (PKR)').pack(side='left',padx=(8,2)); ttk.Entry(top,textvariable=self.bill_discount,width=9).pack(side='left')
        add=ttk.LabelFrame(self.bill_tab,text='Add Item to Bill',padding=8); add.pack(fill='x',pady=10)
        ttk.Label(add,text='Item').grid(row=0,column=0); self.bill_item_combo=ttk.Combobox(add,textvariable=self.bill_item,width=32,state='readonly'); self.bill_item_combo.grid(row=1,column=0,padx=5)
        ttk.Label(add,text='Quantity').grid(row=0,column=1); ttk.Entry(add,textvariable=self.bill_qty,width=12).grid(row=1,column=1,padx=5)
        ttk.Button(add,text='Add to Bill',command=self.add_bill_line).grid(row=1,column=2,padx=8)
        self.cart_tree=self.tree(self.bill_tab,('item','qty','unit','price','total'),('Item','Quantity','Unit','Sale Price','Total'),[300,120,100,140,140],height=10)
        bottom=ttk.Frame(self.bill_tab); bottom.pack(fill='x',pady=6)
        self.bill_total=ttk.Label(bottom,text='Grand Total: PKR 0.00',font=('Segoe UI',15,'bold')); self.bill_total.pack(side='left')
        ttk.Button(bottom,text='Remove Selected',command=self.remove_bill_line).pack(side='right',padx=4)
        ttk.Button(bottom,text='Save Bill & Print',command=self.save_bill).pack(side='right',padx=4)
        self.cart=[]

    def add_bill_line(self):
        name=self.bill_item.get()
        row=self.db.conn.execute('SELECT * FROM items WHERE name=?',(name,)).fetchone()
        if not row:return messagebox.showwarning('Select Item','Choose an item.')
        try: qty=float(self.bill_qty.get())
        except ValueError:return messagebox.showerror('Invalid Quantity','Enter a valid quantity.')
        if qty<=0:return messagebox.showerror('Invalid Quantity','Quantity must be greater than zero.')
        already=sum(x['qty'] for x in self.cart if x['name']==name)
        if qty+already>row['stock']:return messagebox.showerror('Insufficient Stock',f'Available stock: {row["stock"]} {row["unit"]}')
        self.cart.append({'name':name,'qty':qty,'unit':row['unit'],'purchase':row['purchase'],'sale':row['sale'],'total':qty*row['sale']})
        self.refresh_cart()

    def refresh_cart(self):
        self.cart_tree.delete(*self.cart_tree.get_children())
        for x in self.cart:self.cart_tree.insert('', 'end',values=(x['name'],x['qty'],x['unit'],f"{x['sale']:.2f}",f"{x['total']:.2f}"))
        subtotal=sum(x['total'] for x in self.cart)
        try: discount=max(0,float(self.bill_discount.get() or 0))
        except ValueError: discount=0
        self.bill_total.config(text=f"Subtotal: {subtotal:,.2f}   Discount: {discount:,.2f}   Grand Total: PKR {max(0,subtotal-discount):,.2f}")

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
        total=subtotal-discount; received=total if self.payment.get()=='Cash' else 0
        now=datetime.now(); billno=now.strftime('KHS-%Y%m%d-%H%M%S')
        try:
            cur=self.db.conn.execute('INSERT INTO bills(bill_no,created,customer,phone,payment_type,total,received,subtotal,discount) VALUES(?,?,?,?,?,?,?,?,?)',(billno,now.isoformat(timespec='seconds'),self.customer.get().strip(),self.customer_phone.get().strip(),self.payment.get(),total,received,subtotal,discount))
            bid=cur.lastrowid
            if received>0:self.db.conn.execute('INSERT INTO collections(bill_id,created,amount) VALUES(?,?,?)',(bid,now.isoformat(timespec='seconds'),received))
            for x in self.cart:
                self.db.conn.execute('INSERT INTO bill_lines(bill_id,item_name,qty,unit,purchase,sale,total) VALUES(?,?,?,?,?,?,?)',(bid,x['name'],x['qty'],x['unit'],x['purchase'],x['sale'],x['total']))
                self.db.conn.execute('UPDATE items SET stock=stock-? WHERE name=?',(x['qty'],x['name']))
            self.db.conn.commit(); self.print_receipt(bid)
            self.cart=[]; self.refresh_cart(); self.customer.set(''); self.customer_phone.set(''); self.payment.set('Cash'); self.bill_discount.set('0'); self.refresh_all(); messagebox.showinfo('Bill Saved',f'Bill {billno} saved successfully.')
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
        ttk.Label(bar,text='Search bills / customer / phone:').pack(side='left',padx=4)
        self.history_search=tk.StringVar()
        ttk.Entry(bar,textvariable=self.history_search,width=30).pack(side='left',padx=4)
        self.history_search.trace_add('write',lambda *_: self.refresh_history())
        ttk.Button(bar,text='Clear',command=lambda: self.history_search.set('')).pack(side='left',padx=3)
        ttk.Button(bar,text='Refresh',command=self.refresh_history).pack(side='left',padx=6)
        ttk.Button(bar,text='Print Selected Bill',command=self.print_selected_bill).pack(side='left',padx=6)
        ttk.Button(bar,text='Receive Payment',command=self.receive_payment).pack(side='left',padx=6)
        self.history_tree=self.tree(self.history_tab,('bill','date','customer','type','total','received','balance'),('Bill No.','Date','Customer','Payment','Total','Received','Balance'),[180,180,160,90,120,120,120])

    def refresh_history(self):
        if not hasattr(self,'history_tree'):return
        self.history_tree.delete(*self.history_tree.get_children())
        term=self.history_search.get().strip().lower() if hasattr(self,'history_search') else ''
        for b in self.db.conn.execute('SELECT * FROM bills ORDER BY id DESC'):
            searchable=' '.join(str(b[k] or '') for k in ('bill_no','created','customer','phone','payment_type')).lower()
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
        self.daily_text=ttk.Label(self.daily_tab,text='',font=('Segoe UI',13),justify='left'); self.daily_text.pack(anchor='w',pady=20)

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

    def build_profit(self):
        bar=ttk.Frame(self.profit_tab); bar.pack(fill='x')
        self.profit_from=tk.StringVar(value=date.today().isoformat()); self.profit_to=tk.StringVar(value=date.today().isoformat())
        ttk.Label(bar,text='From').pack(side='left'); ttk.Entry(bar,textvariable=self.profit_from,width=14).pack(side='left',padx=4)
        ttk.Label(bar,text='To').pack(side='left'); ttk.Entry(bar,textvariable=self.profit_to,width=14).pack(side='left',padx=4)
        ttk.Button(bar,text='Unlock & View Profit',command=self.show_profit).pack(side='left',padx=6)
        ttk.Button(bar,text='Change Profit Password',command=self.change_password).pack(side='left',padx=6)
        self.profit_text=ttk.Label(self.profit_tab,text='Private report. Password required.',font=('Segoe UI',13),justify='left'); self.profit_text.pack(anchor='w',pady=20)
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

    def build_backup(self):
        ttk.Label(self.backup_tab,text='Automatic backup: one backup per day; keeps the latest 30 files.',font=('Segoe UI',11,'bold')).pack(anchor='w',pady=8)
        ttk.Button(self.backup_tab,text='Create Backup Now',command=self.manual_backup).pack(anchor='w',pady=6)
        ttk.Button(self.backup_tab,text='Restore Backup',command=self.restore_backup).pack(anchor='w',pady=6)
        ttk.Label(self.backup_tab,text='Restore replaces current records. A safety copy is created first.',foreground='#991b1b').pack(anchor='w',pady=8)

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
        self.db.conn.execute('INSERT INTO purchases(created,supplier,item_name,qty,unit,unit_cost,total) VALUES(?,?,?,?,?,?,?)',(now,self.p_supplier.get().strip(),name,qty,row['unit'],cost,total))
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
        self.refresh_items(); self.refresh_history(); self.refresh_daily(); self.refresh_dashboard(); self.refresh_purchases()
        if hasattr(self,'bill_item_combo'):
            names=[r['name'] for r in self.db.conn.execute('SELECT name FROM items ORDER BY name')]; self.bill_item_combo['values']=names
            if self.bill_item.get() not in names:self.bill_item.set(names[0] if names else '')

    def refresh_items(self):
        if not hasattr(self,'items_tree'):return
        self.items_tree.delete(*self.items_tree.get_children())
        term=self.item_search.get().strip().lower() if hasattr(self,'item_search') else ''
        rows=self.db.conn.execute('SELECT * FROM items ORDER BY name').fetchall()
        shown=0
        for r in rows:
            if term and term not in r['name'].lower(): continue
            self.items_tree.insert('','end',values=(r['name'],r['unit'],f"{r['purchase']:.2f}",f"{r['sale']:.2f}",f"{r['stock']:g}"))
            shown+=1
        if hasattr(self,'item_count'):
            self.item_count.config(text=f'Showing {shown} of {len(rows)} items')

    def refresh_dashboard(self):
        if not hasattr(self,'dash_text'):return
        count=self.db.conn.execute('SELECT COUNT(*) n FROM items').fetchone()['n']; stock=self.db.conn.execute('SELECT COALESCE(SUM(stock),0) n FROM items').fetchone()['n']
        today=date.today().isoformat(); rows=self.db.conn.execute('SELECT * FROM bills WHERE substr(created,1,10)=?',(today,)).fetchall(); sales=sum(r['total'] for r in rows)
        stock_value=self.db.conn.execute('SELECT COALESCE(SUM(stock*purchase),0) n FROM items').fetchone()['n']
        low=self.db.conn.execute('SELECT name,stock FROM items WHERE stock<=? ORDER BY stock,name',(float(self.db.setting('low_stock_level') or 5),)).fetchall()
        lowtxt=', '.join(f"{r['name']} ({r['stock']:g})" for r in low) if low else 'None'
        self.dash_text.config(text=f"Today's Date: {today}\nItems in Inventory: {count}\nTotal Stock Quantity: {stock:g}\nEstimated Stock Cost Value: PKR {stock_value:,.2f}\nToday's Bills: {len(rows)}\nToday's Sales: PKR {sales:,.2f}\nLOW STOCK ALERT (threshold {self.db.setting('low_stock_level') or '5'}): {lowtxt}")

if __name__=='__main__':
    App().mainloop()
