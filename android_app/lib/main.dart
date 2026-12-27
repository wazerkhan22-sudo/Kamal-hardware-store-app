import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

const shopName = "Kamal Khan & Brother's Hardware Store";
const shopAddress = 'Sabzi Gali, Wana';
const shopPhone = '0307-7757530';
const red = Color(0xFFB71C1C);
final money = NumberFormat('#,##0.00');
String stamp() => DateTime.now().toIso8601String();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ShopDB.instance.database;
  runApp(const KamalApp());
}

class ShopDB {
  ShopDB._();
  static final instance = ShopDB._();
  Database? _db;
  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    final dir = await getDatabasesPath();
    _db = await openDatabase(p.join(dir, 'kamal_hardware.db'), version: 4,
      onCreate: (db, v) async {
        await db.execute('CREATE TABLE items(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,unit TEXT NOT NULL,price REAL NOT NULL,stock REAL NOT NULL,category TEXT NOT NULL DEFAULT "",purchase_price REAL NOT NULL DEFAULT 0)');
        await db.execute('CREATE TABLE bills(id INTEGER PRIMARY KEY AUTOINCREMENT,bill_no TEXT NOT NULL,customer TEXT,date TEXT NOT NULL,total REAL NOT NULL,discount REAL NOT NULL DEFAULT 0,discount_percent REAL NOT NULL DEFAULT 0,paid REAL NOT NULL DEFAULT 0)');
        await db.execute('CREATE TABLE bill_items(id INTEGER PRIMARY KEY AUTOINCREMENT,bill_id INTEGER NOT NULL,item_name TEXT NOT NULL,qty REAL NOT NULL,unit TEXT NOT NULL,price REAL NOT NULL,total REAL NOT NULL,cost_price REAL NOT NULL DEFAULT 0)');
        await db.execute('CREATE TABLE customers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT NOT NULL DEFAULT "")');
        await db.execute('CREATE TABLE suppliers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT NOT NULL DEFAULT "")');
        await db.execute('CREATE TABLE purchases(id INTEGER PRIMARY KEY AUTOINCREMENT,supplier TEXT,date TEXT NOT NULL,total REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
        await db.execute('CREATE TABLE purchase_items(id INTEGER PRIMARY KEY AUTOINCREMENT,purchase_id INTEGER NOT NULL,item_id INTEGER NOT NULL,item_name TEXT NOT NULL,qty REAL NOT NULL,cost_price REAL NOT NULL,total REAL NOT NULL)');
        await db.execute('CREATE TABLE supplier_payments(id INTEGER PRIMARY KEY AUTOINCREMENT,supplier TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
        await db.execute('CREATE TABLE expenses(id INTEGER PRIMARY KEY AUTOINCREMENT,title TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL)');
        await db.execute('CREATE TABLE payments(id INTEGER PRIMARY KEY AUTOINCREMENT,customer TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
        await db.execute('CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT NOT NULL)');
      },
      onUpgrade: (db, old, current) async {
        if (old < 2) {
          await db.execute('ALTER TABLE bills ADD COLUMN discount REAL NOT NULL DEFAULT 0');
          await db.execute('ALTER TABLE bills ADD COLUMN paid REAL NOT NULL DEFAULT 0');
          await db.execute('ALTER TABLE items ADD COLUMN category TEXT NOT NULL DEFAULT ""');
          await db.execute('CREATE TABLE IF NOT EXISTS customers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT NOT NULL DEFAULT "")');
          await db.execute('CREATE TABLE IF NOT EXISTS suppliers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT NOT NULL DEFAULT "")');
          await db.execute('CREATE TABLE IF NOT EXISTS purchases(id INTEGER PRIMARY KEY AUTOINCREMENT,supplier TEXT,date TEXT NOT NULL,total REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
          await db.execute('CREATE TABLE IF NOT EXISTS expenses(id INTEGER PRIMARY KEY AUTOINCREMENT,title TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL)');
          await db.execute('CREATE TABLE IF NOT EXISTS payments(id INTEGER PRIMARY KEY AUTOINCREMENT,customer TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
        }
        if (old < 3) await db.execute('ALTER TABLE bills ADD COLUMN discount_percent REAL NOT NULL DEFAULT 0');
        if (old < 4) {
          await db.execute('ALTER TABLE items ADD COLUMN purchase_price REAL NOT NULL DEFAULT 0');
          await db.execute('ALTER TABLE bill_items ADD COLUMN cost_price REAL NOT NULL DEFAULT 0');
          await db.execute('CREATE TABLE IF NOT EXISTS purchase_items(id INTEGER PRIMARY KEY AUTOINCREMENT,purchase_id INTEGER NOT NULL,item_id INTEGER NOT NULL,item_name TEXT NOT NULL,qty REAL NOT NULL,cost_price REAL NOT NULL,total REAL NOT NULL)');
          await db.execute('CREATE TABLE IF NOT EXISTS supplier_payments(id INTEGER PRIMARY KEY AUTOINCREMENT,supplier TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
          await db.execute('CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY,value TEXT NOT NULL)');
        }
      });
    return _db!;
  }
  Future<List<Map<String,dynamic>>> rows(String table) async => (await database).query(table, orderBy: 'id DESC');
  Future<List<Map<String,dynamic>>> items() async => (await database).query('items', orderBy: 'name COLLATE NOCASE');
  Future<void> saveItem({int? id,required String name,required String unit,required double price,required double stock,required double cost,String category=''}) async {
    final db=await database; final v={'name':name,'unit':unit,'price':price,'stock':stock,'purchase_price':cost,'category':category};
    if(id==null){await db.insert('items',v);}else{await db.update('items',v,where:'id=?',whereArgs:[id]);}
  }
  Future<void> addStock(int id,double qty) async => (await database).rawUpdate('UPDATE items SET stock=stock+? WHERE id=?',[qty,id]);
  Future<void> deleteItem(int id) async => (await database).delete('items',where:'id=?',whereArgs:[id]);
  Future<void> createBill({required String customer,required List<CartLine> cart,required double discount,required double discountPercent,required double paid}) async {
    final db=await database; final now=DateTime.now(); final sub=cart.fold<double>(0,(s,e)=>s+e.total); final total=(sub-discount).clamp(0,double.infinity).toDouble();
    final billNo=DateFormat('yyyyMMdd-HHmmss').format(now);
    await db.transaction((t) async {
      for(final line in cart){final r=await t.query('items',columns:['stock','purchase_price'],where:'id=?',whereArgs:[line.id]); if(r.isEmpty||(r.first['stock'] as num).toDouble()<line.qty) throw Exception('Not enough stock: ${line.name}');}
      final id=await t.insert('bills',{'bill_no':billNo,'customer':customer,'date':now.toIso8601String(),'total':total,'discount':discount,'discount_percent':discountPercent,'paid':paid});
      for(final line in cart){final r=await t.query('items',columns:['purchase_price'],where:'id=?',whereArgs:[line.id]); final cost=(r.first['purchase_price'] as num).toDouble();
        await t.insert('bill_items',{'bill_id':id,'item_name':line.name,'qty':line.qty,'unit':line.unit,'price':line.price,'total':line.total,'cost_price':cost});
        await t.rawUpdate('UPDATE items SET stock=stock-? WHERE id=?',[line.qty,line.id]);}
    });
  }
  Future<List<Map<String,dynamic>>> billDetails(int id) async => (await database).query('bill_items',where:'bill_id=?',whereArgs:[id]);
  Future<void> addPerson(String table,String name,String phone) async => (await database).insert(table,{'name':name,'phone':phone});
  Future<void> addExpense(String title,double amount) async => (await database).insert('expenses',{'title':title,'amount':amount,'date':stamp()});
  Future<void> addPayment(String customer,double amount,String note) async => (await database).insert('payments',{'customer':customer,'amount':amount,'note':note,'date':stamp()});
  Future<void> addSupplierPayment(String supplier,double amount,String note) async => (await database).insert('supplier_payments',{'supplier':supplier,'amount':amount,'note':note,'date':stamp()});
  Future<void> addPurchase({required String supplier,required String note,required List<PurchaseLine> lines}) async {
    final db=await database; final total=lines.fold<double>(0,(s,e)=>s+e.total); if(lines.isEmpty) throw Exception('Add at least one item');
    await db.transaction((t) async {final id=await t.insert('purchases',{'supplier':supplier,'note':note,'total':total,'date':stamp()});
      for(final l in lines){await t.insert('purchase_items',{'purchase_id':id,'item_id':l.id,'item_name':l.name,'qty':l.qty,'cost_price':l.cost,'total':l.total});
        await t.rawUpdate('UPDATE items SET stock=stock+?,purchase_price=? WHERE id=?',[l.qty,l.cost,l.id]);}});
  }
  Future<String?> setting(String key) async {final r=await (await database).query('settings',where:'key=?',whereArgs:[key]);return r.isEmpty?null:r.first['value'] as String;}
  Future<void> setSetting(String key,String value) async => (await database).insert('settings',{'key':key,'value':value},conflictAlgorithm:ConflictAlgorithm.replace);
  Future<Map<String,double>> ledger(String person,{required bool supplier}) async {
    final db=await database;
    if(supplier){final a=await db.rawQuery('SELECT COALESCE(SUM(total),0) v FROM purchases WHERE supplier=?',[person]);final b=await db.rawQuery('SELECT COALESCE(SUM(amount),0) v FROM supplier_payments WHERE supplier=?',[person]);return {'debit':(a.first['v'] as num).toDouble(),'credit':(b.first['v'] as num).toDouble()};}
    final a=await db.rawQuery('SELECT COALESCE(SUM(total),0) v FROM bills WHERE customer=?',[person]);final b=await db.rawQuery('SELECT COALESCE(SUM(amount),0) v FROM payments WHERE customer=?',[person]);final c=await db.rawQuery('SELECT COALESCE(SUM(paid),0) v FROM bills WHERE customer=?',[person]);return {'debit':(a.first['v'] as num).toDouble(),'credit':(b.first['v'] as num).toDouble()+(c.first['v'] as num).toDouble()};
  }
}

class CartLine {final int id;final String name,unit;final double qty,price;CartLine({required this.id,required this.name,required this.unit,required this.qty,required this.price});double get total=>qty*price;}
class PurchaseLine {final int id;final String name;final double qty,cost;PurchaseLine({required this.id,required this.name,required this.qty,required this.cost});double get total=>qty*cost;}

class KamalApp extends StatelessWidget {const KamalApp({super.key});@override Widget build(BuildContext context)=>MaterialApp(debugShowCheckedModeBanner:false,title:'Kamal Hardware Store',theme:ThemeData(useMaterial3:true,colorScheme:ColorScheme.fromSeed(seedColor:red),appBarTheme:const AppBarTheme(backgroundColor:red,foregroundColor:Colors.white),scaffoldBackgroundColor:const Color(0xFFFFF8F8),cardTheme:const CardThemeData(color:Colors.white,elevation:2)),home:const HomePage());}
class HomePage extends StatefulWidget {const HomePage({super.key});@override State<HomePage> createState()=>_HomePageState();}
class _HomePageState extends State<HomePage>{int index=0,version=0;final labels=['Home','Stock','New Bill','History','More'];final icons=[Icons.dashboard,Icons.inventory_2,Icons.point_of_sale,Icons.history,Icons.menu];@override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text(shopName,style:TextStyle(fontSize:16)),centerTitle:true),body:IndexedStack(index:index,children:[DashboardPage(key:ValueKey('d$version')),InventoryPage(key:ValueKey('i$version')),const BillingPage(),HistoryPage(key:ValueKey('h$version')),const MorePage()]),bottomNavigationBar:NavigationBar(selectedIndex:index,onDestinationSelected:(v)=>setState((){index=v;version++;}),destinations:List.generate(5,(i)=>NavigationDestination(icon:Icon(icons[i]),label:labels[i]))));}

class DashboardPage extends StatelessWidget {const DashboardPage({super.key});Future<Map<String,dynamic>> load() async {final db=await ShopDB.instance.database;Future<double> sum(String q)=>db.rawQuery(q).then((r)=>(r.first['v'] as num).toDouble());final today=DateFormat('yyyy-MM-dd').format(DateTime.now());return {'items':Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM items'))??0,'bills':Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM bills'))??0,'low':Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM items WHERE stock<=5'))??0,'sales':await sum('SELECT COALESCE(SUM(total),0) v FROM bills'),'expenses':await sum('SELECT COALESCE(SUM(amount),0) v FROM expenses'),'today':(await db.rawQuery('SELECT COALESCE(SUM(total),0) v FROM bills WHERE date(date)=?',[today])).first['v'] as num};}
@override Widget build(BuildContext context)=>FutureBuilder<Map<String,dynamic>>(future:load(),builder:(c,s){final d=s.data??{};return ListView(padding:const EdgeInsets.all(14),children:[const Text('Store Dashboard',style:TextStyle(fontSize:23,fontWeight:FontWeight.bold)),const Text('$shopAddress  |  $shopPhone'),const SizedBox(height:14),Wrap(spacing:10,runSpacing:10,children:[stat('Items','${d['items']??0}',Icons.inventory_2),stat('Bills','${d['bills']??0}',Icons.receipt),stat('Total Sales','${money.format(d['sales']??0)} PKR',Icons.payments),stat('Expenses','${money.format(d['expenses']??0)} PKR',Icons.money_off),stat('Today Sales','${money.format(d['today']??0)} PKR',Icons.today),stat('Low Stock','${d['low']??0}',Icons.warning)]),const SizedBox(height:12),const Text('منافع کی رقم یہاں ظاہر نہیں کی جاتی۔ اسے Private Profit Report میں دیکھیں۔')]);});
Widget stat(String t,String v,IconData i)=>SizedBox(width:155,child:Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(i,color:red,size:28),const SizedBox(height:8),Text(t),Text(v,style:const TextStyle(fontWeight:FontWeight.bold,fontSize:16))]))));}

class InventoryPage extends StatefulWidget {const InventoryPage({super.key});@override State<InventoryPage> createState()=>_InventoryPageState();}
class _InventoryPageState extends State<InventoryPage> {
  final search = TextEditingController();

  Future<void> edit([Map<String, dynamic>? x]) async {
    final n = TextEditingController(text: x?['name'] ?? '');
    final cat = TextEditingController(text: x?['category'] ?? '');
    final price = TextEditingController(text: x?['price']?.toString() ?? '');
    final cost = TextEditingController(text: x?['purchase_price']?.toString() ?? '0');
    final stock = TextEditingController(text: x?['stock']?.toString() ?? '0');
    String unit = x?['unit'] ?? 'PCS';
    await showDialog(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, sd) => AlertDialog(
        title: Text(x == null ? 'Add Item' : 'Edit Item'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          field(n, 'Item Name'), field(cat, 'Category'),
          field(cost, 'Purchase Cost (PKR)', num: true),
          field(price, 'Sale Price (PKR)', num: true),
          field(stock, 'Opening Stock', num: true),
          DropdownButtonFormField<String>(value: unit,
            items: ['KG','PCS','Dozen','Meter','Foot'].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
            onChanged: (v) { if (v != null) sd(() => unit = v); }),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () async {
            final a = double.tryParse(price.text);
            final b = double.tryParse(stock.text);
            final co = double.tryParse(cost.text) ?? 0;
            if (n.text.trim().isEmpty || a == null || b == null || a < 0 || b < 0 || co < 0) return;
            await ShopDB.instance.saveItem(id: x?['id'] as int?, name: n.text.trim(), category: cat.text.trim(), unit: unit, price: a, stock: b, cost: co);
            if (ctx.mounted) Navigator.pop(ctx);
            setState(() {});
          }, child: const Text('Save')),
        ],
      ),
    ));
  }

  Future<void> addStock(Map<String, dynamic> x) async {
    final c = TextEditingController();
    await showDialog(context: context, builder: (ctx) => AlertDialog(
      title: Text('Add Stock: ${x['name']}'), content: field(c, 'Quantity', num: true),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () async {
          final v = double.tryParse(c.text);
          if (v == null || v <= 0) return;
          await ShopDB.instance.addStock(x['id'] as int, v);
          if (ctx.mounted) Navigator.pop(ctx);
          setState(() {});
        }, child: const Text('Add')),
      ],
    ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    floatingActionButton: FloatingActionButton.extended(onPressed: () => edit(), icon: const Icon(Icons.add), label: const Text('Add Item')),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: ShopDB.instance.items(),
      builder: (c, s) {
        final all = s.data ?? [];
        final q = search.text.toLowerCase();
        final list = all.where((x) => ('${x['name']} ${x['category']}').toLowerCase().contains(q)).toList();
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        return Column(children: [
          Padding(padding: const EdgeInsets.all(12), child: TextField(controller: search, onChanged: (_) => setState(() {}), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search item/category', border: OutlineInputBorder()))),
          Expanded(child: list.isEmpty ? const Center(child: Text('No items found')) : ListView.builder(
            padding: const EdgeInsets.only(bottom: 80), itemCount: list.length,
            itemBuilder: (c, i) {
              final x = list[i];
              final low = (x['stock'] as num) <= 5;
              return Card(child: ListTile(
                title: Text('${x['name']}'),
                subtitle: Text('Cost: ${x['purchase_price']} | Sale: ${x['price']} PKR\nStock: ${x['stock']} ${x['unit']}${low ? '  • LOW STOCK' : ''}'),
                isThreeLine: true,
                trailing: PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'edit') await edit(x);
                    if (v == 'stock') await addStock(x);
                    if (v == 'delete') { await ShopDB.instance.deleteItem(x['id'] as int); setState(() {}); }
                  },
                  itemBuilder: (_) => const [PopupMenuItem(value: 'edit', child: Text('Edit')), PopupMenuItem(value: 'stock', child: Text('Add Stock')), PopupMenuItem(value: 'delete', child: Text('Delete'))],
                ),
              ));
            },
          )),
        ]);
      },
    ),
  );
}

class BillingPage extends StatefulWidget {
  const BillingPage({super.key});
  @override State<BillingPage> createState() => _BillingPageState();
}
class _BillingPageState extends State<BillingPage> {
  final customer = TextEditingController();
  final qty = TextEditingController(text: '1');
  final discount = TextEditingController(text: '0');
  final paid = TextEditingController(text: '0');
  List<Map<String, dynamic>> items = [];
  final cart = <CartLine>[];
  int? selected;
  @override void initState() { super.initState(); load(); }
  Future<void> load() async { final x = await ShopDB.instance.items(); if (mounted) setState(() => items = x); }
  double get subtotal => cart.fold(0, (s, e) => s + e.total);
  double get percent => (double.tryParse(discount.text) ?? 0).clamp(0, 100).toDouble();
  double get disc => subtotal * percent / 100;
  double get total => subtotal - disc;
  void add() {
    final id = selected; final q = double.tryParse(qty.text);
    if (id == null || q == null || q <= 0) return;
    final x = items.firstWhere((e) => e['id'] == id);
    final existing = cart.where((e) => e.id == id).fold<double>(0, (s, e) => s + e.qty);
    if (existing + q > (x['stock'] as num).toDouble()) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Not enough stock'))); return; }
    setState(() { cart.add(CartLine(id: id, name: '${x['name']}', unit: '${x['unit']}', qty: q, price: (x['price'] as num).toDouble())); qty.text = '1'; });
  }
  Future<void> save() async {
    final pmt = double.tryParse(paid.text) ?? 0;
    if (cart.isEmpty || percent < 0 || percent > 100 || pmt < 0 || pmt > total) return;
    try {
      await ShopDB.instance.createBill(customer: customer.text.trim(), cart: cart, discount: disc, discountPercent: percent, paid: pmt);
      if (!mounted) return;
      setState(() { cart.clear(); customer.clear(); discount.text = '0'; paid.text = '0'; selected = null; });
      await load();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bill saved')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'))); }
  }
  @override Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(12), children: [
    const Text('Create New Bill', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
    field(customer, 'Customer Name / Phone'),
    DropdownButtonFormField<int>(value: selected, decoration: const InputDecoration(labelText: 'Select Item', border: OutlineInputBorder()), items: items.map((x) => DropdownMenuItem(value: x['id'] as int, child: Text('${x['name']} (${x['stock']} ${x['unit']})'))).toList(), onChanged: (v) => setState(() => selected = v)),
    const SizedBox(height: 8),
    Row(children: [Expanded(child: field(qty, 'Quantity', num: true)), const SizedBox(width: 8), FilledButton(onPressed: add, child: const Text('Add'))]),
    const Divider(),
    ...cart.asMap().entries.map((e) => Card(child: ListTile(title: Text(e.value.name), subtitle: Text('${e.value.qty} ${e.value.unit} × ${e.value.price} = ${money.format(e.value.total)}'), trailing: IconButton(onPressed: () => setState(() => cart.removeAt(e.key)), icon: const Icon(Icons.delete))))),
    field(discount, 'Discount (%)', num: true, changed: (_) => setState(() {})),
    Text('Discount Amount: ${money.format(disc)} PKR'),
    field(paid, 'Amount Received (PKR)', num: true),
    Text('Subtotal: ${money.format(subtotal)} PKR'),
    Text('Grand Total: ${money.format(total)} PKR', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 21)),
    Text('Balance Due: ${money.format(total - (double.tryParse(paid.text) ?? 0))} PKR'),
    const SizedBox(height: 8),
    FilledButton.icon(onPressed: cart.isEmpty ? null : save, icon: const Icon(Icons.save), label: const Text('Save Bill')),
  ]);
}

class HistoryPage extends StatefulWidget { const HistoryPage({super.key}); @override State<HistoryPage> createState() => _HistoryPageState(); }
class _HistoryPageState extends State<HistoryPage> {
  final search = TextEditingController();
  Future<void> printBill(Map<String, dynamic> b) async {
    final lines = await ShopDB.instance.billDetails(b['id'] as int);
    final doc = pw.Document();
    doc.addPage(pw.Page(build: (c) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text(shopName, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
      pw.Text(shopAddress), pw.Text(shopPhone), pw.Divider(),
      pw.Text('Bill: ${b['bill_no']}'), pw.Text('Customer: ${b['customer'] ?? ''}'), pw.Text('Date: ${b['date']}'),
      pw.Table.fromTextArray(headers: ['Item','Qty','Price','Total'], data: lines.map((x) => [x['item_name'].toString(), x['qty'].toString(), x['price'].toString(), x['total'].toString()]).toList()),
      pw.Text('Discount: ${b['discount_percent']}% (${b['discount']} PKR)'),
      pw.Text('Grand Total: ${b['total']} PKR'), pw.Text('Paid: ${b['paid']} PKR'),
      pw.Text('Balance: ${((b['total'] as num) - (b['paid'] as num)).toStringAsFixed(2)} PKR'), pw.SizedBox(height: 15), pw.Text('Thank You!'),
    ])));
    await Printing.layoutPdf(onLayout: (_) async => doc.save());
  }
  @override Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
    future: ShopDB.instance.rows('bills'),
    builder: (c, s) {
      final all = s.data ?? []; final q = search.text.toLowerCase();
      final list = all.where((b) => ('${b['bill_no']} ${b['customer'] ?? ''} ${b['date']}').toLowerCase().contains(q)).toList();
      if (!s.hasData) return const Center(child: CircularProgressIndicator());
      return Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: TextField(controller: search, onChanged: (_) => setState(() {}), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search bill/customer', border: OutlineInputBorder()))),
        Expanded(child: list.isEmpty ? const Center(child: Text('No bills yet')) : ListView.builder(itemCount: list.length, itemBuilder: (c, i) {
          final b = list[i];
          return Card(child: ListTile(title: Text('Bill ${b['bill_no']}'), subtitle: Text('${b['customer'] ?? ''}\n${b['date']}\nPaid: ${money.format(b['paid'])} | Due: ${money.format((b['total'] as num) - (b['paid'] as num))}'), isThreeLine: true, trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Text('${money.format(b['total'])} PKR'), IconButton(onPressed: () => printBill(b), icon: const Icon(Icons.print, size: 20))])));
        })),
      ]);
    },
  );
}

class MorePage extends StatelessWidget{const MorePage({super.key});@override Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(12),children:[const Text('Business Tools',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold)),tool(context,'Customers',Icons.people,'customers'),tool(context,'Suppliers',Icons.local_shipping,'suppliers'),tool(context,'Record Purchase (adds stock)',Icons.shopping_cart,'purchase'),tool(context,'Record Expense',Icons.money_off,'expense'),tool(context,'Receive Customer Payment',Icons.payments,'payment'),tool(context,'Pay Supplier',Icons.payment,'supplierPayment'),tool(context,'Customer Ledger',Icons.person_search,'customerLedger'),tool(context,'Supplier Ledger',Icons.receipt_long,'supplierLedger'),tool(context,'Sales & Profit Reports',Icons.bar_chart,'reports'),tool(context,'Private Profit Report',Icons.lock,'private'),tool(context,'Backup & Restore',Icons.backup,'backup'),const Divider(),const Text(shopName,style:TextStyle(fontWeight:FontWeight.bold)),const Text('$shopAddress\nPhone: $shopPhone')]);Widget tool(BuildContext c,String t,IconData i,String type)=>Card(child:ListTile(leading:Icon(i,color:red),title:Text(t),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>ToolPage(type:type,title:t)))));}

class ToolPage extends StatefulWidget{final String type,title;const ToolPage({super.key,required this.type,required this.title});@override State<ToolPage> createState()=>_ToolPageState();}
class _ToolPageState extends State<ToolPage>{final name=TextEditingController(),phone=TextEditingController(),amount=TextEditingController(),note=TextEditingController(),pin=TextEditingController();List<Map<String,dynamic>> items=[];final selectedLines=<PurchaseLine>[];int? selected;final qty=TextEditingController(text:'1'),cost=TextEditingController();bool unlocked=false;
@override void initState(){super.initState();if(widget.type=='purchase')loadItems();if(widget.type=='private')checkPin();}Future<void> loadItems()async{items=await ShopDB.instance.items();if(mounted)setState((){});}Future<void> checkPin()async{await ShopDB.instance.setting('profit_pin');}String hashPin(String s)=>sha256.convert(utf8.encode(s)).toString();
Future<void> save()async{final v=double.tryParse(amount.text);try{switch(widget.type){case 'customers':case 'suppliers':if(name.text.trim().isEmpty)return;await ShopDB.instance.addPerson(widget.type,name.text.trim(),phone.text.trim());break;case 'expense':if(name.text.trim().isEmpty||v==null||v<=0)return;await ShopDB.instance.addExpense(name.text.trim(),v);break;case 'payment':if(name.text.trim().isEmpty||v==null||v<=0)return;await ShopDB.instance.addPayment(name.text.trim(),v,note.text.trim());break;case 'supplierPayment':if(name.text.trim().isEmpty||v==null||v<=0)return;await ShopDB.instance.addSupplierPayment(name.text.trim(),v,note.text.trim());break;case 'purchase':await ShopDB.instance.addPurchase(supplier:name.text.trim(),note:note.text.trim(),lines:selectedLines);selectedLines.clear();break;}if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Saved successfully')));name.clear();phone.clear();amount.clear();note.clear();setState((){});}}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}}
Future<void> setPin()async{final first=TextEditingController(),second=TextEditingController();await showDialog(context:context,builder:(ctx)=>AlertDialog(title:const Text('Set Private Report Password'),content:Column(mainAxisSize:MainAxisSize.min,children:[field(first,'New password'),field(second,'Confirm password')]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()async{if(first.text.length<4||first.text!=second.text)return;await ShopDB.instance.setSetting('profit_pin',hashPin(first.text));if(ctx.mounted)Navigator.pop(ctx);if(mounted)setState(()=>unlocked=true);},child:const Text('Save'))]));}
Future<void> unlock()async{final saved=await ShopDB.instance.setting('profit_pin');if(saved==null){await setPin();return;}if(hashPin(pin.text)==saved){setState(()=>unlocked=true);}else{ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Wrong password')));}}
Future<void> changePin()async{final old=TextEditingController(),first=TextEditingController(),second=TextEditingController();final saved=await ShopDB.instance.setting('profit_pin');if(!mounted)return;await showDialog(context:context,builder:(ctx)=>AlertDialog(title:const Text('Change Private Report Password'),content:Column(mainAxisSize:MainAxisSize.min,children:[field(old,'Current password'),field(first,'New password'),field(second,'Confirm new password')]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()async{if(saved==null||hashPin(old.text)!=saved||first.text.length<4||first.text!=second.text)return;await ShopDB.instance.setSetting('profit_pin',hashPin(first.text));if(ctx.mounted)Navigator.pop(ctx);if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Password changed')));},child:const Text('Update'))]));}
Future<Map<String,double>> report()async{final db=await ShopDB.instance.database;Future<double> sum(String sql)=>db.rawQuery(sql).then((r)=>(r.first['v'] as num).toDouble());final today=DateFormat('yyyy-MM-dd').format(DateTime.now());final week=DateFormat('yyyy-MM-dd').format(DateTime.now().subtract(Duration(days:DateTime.now().weekday-1)));final month=DateFormat('yyyy-MM-01').format(DateTime.now());Future<double> since(String d)=>db.rawQuery('SELECT COALESCE(SUM(total),0) v FROM bills WHERE date(date)>=?',[d]).then((r)=>(r.first['v'] as num).toDouble());final sales=await sum('SELECT COALESCE(SUM(total),0) v FROM bills');final costs=await sum('SELECT COALESCE(SUM(qty*cost_price),0) v FROM bill_items');final expenses=await sum('SELECT COALESCE(SUM(amount),0) v FROM expenses');final purchases=await sum('SELECT COALESCE(SUM(total),0) v FROM purchases');final todaySales=(await db.rawQuery('SELECT COALESCE(SUM(total),0) v FROM bills WHERE date(date)=?',[today])).first['v'] as num;return {'sales':sales,'costs':costs,'gross':sales-costs,'expenses':expenses,'net':sales-costs-expenses,'purchases':purchases,'today':todaySales.toDouble(),'week':await since(week),'month':await since(month)};}
Future<void> backup()async{final db=await ShopDB.instance.database;await db.rawQuery('PRAGMA wal_checkpoint(FULL)');final source=p.join(await getDatabasesPath(),'kamal_hardware.db');final dir=await getApplicationDocumentsDirectory();final file=File(p.join(dir,'KamalHardwareBackup_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.db'));await File(source).copy(file.path);await Share.shareXFiles([XFile(file.path)],text:'Kamal Hardware Store database backup');}
Future<void> restore()async{final result=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['db']);if(result==null||result.files.single.path==null)return;final path=result.files.single.path!;final picked=await openDatabase(path,readOnly:true);final check=await picked.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='items'");await picked.close();if(check.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('This is not a valid store backup')));return;}final db=await ShopDB.instance.database;await db.close();ShopDB.instance._db=null;final target=p.join(await getDatabasesPath(),'kamal_hardware.db');await File(path).copy(target);await ShopDB.instance.database;if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Backup restored. Please reopen the app.')));}}
@override Widget build(BuildContext context){if(widget.type=='reports'||widget.type=='private')return Scaffold(appBar:AppBar(title:Text(widget.title)),body:widget.type=='private'&&!unlocked?ListView(padding:const EdgeInsets.all(18),children:[const Text('Private Profit Report is password protected.'),field(pin,'Password'),FilledButton(onPressed:unlock,child:const Text('Unlock'))]):widget.type=='private'?FutureBuilder<Map<String,double>>(future:report(),builder:(c,s)=>reportList(s.data??{},private:true)):FutureBuilder<Map<String,double>>(future:report(),builder:(c,s)=>reportList(s.data??{},private:false)));
if(widget.type=='backup')return Scaffold(appBar:AppBar(title:Text(widget.title)),body:Padding(padding:const EdgeInsets.all(18),child:Column(children:[const Text('Backup your complete store database or restore a previous .db backup.'),const SizedBox(height:18),FilledButton.icon(onPressed:backup,icon:const Icon(Icons.share),label:const Text('Create & Share Backup')),const SizedBox(height:12),OutlinedButton.icon(onPressed:restore,icon:const Icon(Icons.restore),label:const Text('Restore Backup'))])));
if(widget.type=='customerLedger'||widget.type=='supplierLedger')return ledgerPage();
return Scaffold(appBar:AppBar(title:Text(widget.title)),body:ListView(padding:const EdgeInsets.all(16),children:[if(widget.type=='customers'||widget.type=='suppliers')... [field(name,'Name'),field(phone,'Phone')] else if(widget.type=='purchase')... [field(name,'Supplier Name'),DropdownButtonFormField<int>(value:selected,decoration:const InputDecoration(labelText:'Select item'),items:items.map((x)=>DropdownMenuItem(value:x['id'] as int,child:Text('${x['name']} (${x['stock']} ${x['unit']})'))).toList(),onChanged:(v)=>setState(()=>selected=v)),field(qty,'Quantity',num:true),field(cost,'Purchase Cost per Unit (PKR)',num:true),FilledButton(onPressed:(){final id=selected,q=double.tryParse(qty.text),co=double.tryParse(cost.text);if(id==null||q==null||co==null||q<=0||co<0)return;final x=items.firstWhere((e)=>e['id']==id);setState(()=>selectedLines.add(PurchaseLine(id:id,name:'${x['name']}',qty:q,cost:co)));},child:const Text('Add Purchase Item')), ...selectedLines.map((x)=>ListTile(title:Text(x.name),subtitle:Text('${x.qty} × ${x.cost}'),trailing:Text('${money.format(x.total)}'))),Text('Purchase Total: ${money.format(selectedLines.fold<double>(0,(s,e)=>s+e.total))} PKR'),field(note,'Note')] else ...[field(name,widget.type=='expense'?'Expense Title':widget.type=='payment'?'Customer Name':'Supplier Name'),field(amount,'Amount (PKR)',num:true),field(note,'Note')],const SizedBox(height:12),FilledButton(onPressed:save,child:const Text('Save'))]));}
Widget reportList(Map<String,double> r,{required bool private})=>ListView(padding:const EdgeInsets.all(16),children:[reportRow('Today Sales',r['today']??0),reportRow('This Week Sales',r['week']??0),reportRow('This Month Sales',r['month']??0),reportRow('All-Time Sales',r['sales']??0),if(private)...[const Divider(),const Text('نوٹ: پرانے بلوں کی خرید قیمت محفوظ نہیں تھی؛ اس لیے ان کا منافع مکمل درست نہیں۔ نئے بلوں سے حساب بہتر ہوگا۔'),reportRow('Estimated Cost of Goods Sold',r['costs']??0),reportRow('Gross Profit (estimate)',r['gross']??0),reportRow('Expenses',r['expenses']??0),reportRow('Estimated Net Profit',r['net']??0),FilledButton(onPressed:changePin,child:const Text('Change Private Report Password'))]else ...[reportRow('Expenses',r['expenses']??0),reportRow('Purchases',r['purchases']??0)]]);
Widget reportRow(String label,double value)=>Card(child:ListTile(title:Text(label),trailing:Text('${money.format(value)} PKR',style:const TextStyle(fontWeight:FontWeight.bold))));
Widget ledgerPage()=>Scaffold(appBar:AppBar(title:Text(widget.title)),body:FutureBuilder<List<Map<String,dynamic>>>(future:ShopDB.instance.rows(widget.type=='customerLedger'?'customers':'suppliers'),builder:(c,s){final list=s.data??[];if(!s.hasData)return const Center(child:CircularProgressIndicator());return ListView(children:list.map((x)=>FutureBuilder<Map<String,double>>(future:ShopDB.instance.ledger('${x['name']}',supplier:widget.type=='supplierLedger'),builder:(c,v){final d=v.data??{};final balance=(d['debit']??0)-(d['credit']??0);return Card(child:ListTile(title:Text('${x['name']}'),subtitle:Text('Total: ${money.format(d['debit']??0)} | Paid/Received: ${money.format(d['credit']??0)}'),trailing:Text('${money.format(balance)} PKR\n${widget.type=='supplierLedger'?'Payable':'Due'}',textAlign:TextAlign.end)));})).toList());}));
}

Widget field(TextEditingController c,String label,{bool num=false,ValueChanged<String>? changed})=>Padding(padding:const EdgeInsets.only(bottom:10),child:TextField(controller:c,onChanged:changed,keyboardType:num?const TextInputType.numberWithOptions(decimal:true):TextInputType.text,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder())));
