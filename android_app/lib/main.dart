import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

const shopName = "Kamal Khan & Brother's Hardware Store";
const shopAddress = "Sabzi Gali, Wana";
const shopPhone = "0307-7757530";
final money = NumberFormat('#,##0.00');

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
    if (_db != null) return _db!;
    final path = await getDatabasesPath();
    _db = await openDatabase(
      p.join(path, 'kamal_hardware.db'),
      version: 3,
      onCreate: (db, version) async {
        await db.execute('CREATE TABLE items(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,unit TEXT NOT NULL,price REAL NOT NULL,stock REAL NOT NULL,category TEXT NOT NULL DEFAULT "")');
        await db.execute('CREATE TABLE bills(id INTEGER PRIMARY KEY AUTOINCREMENT,bill_no TEXT NOT NULL,customer TEXT,date TEXT NOT NULL,total REAL NOT NULL,discount REAL NOT NULL DEFAULT 0,discount_percent REAL NOT NULL DEFAULT 0,paid REAL NOT NULL DEFAULT 0)');
        await db.execute('CREATE TABLE bill_items(id INTEGER PRIMARY KEY AUTOINCREMENT,bill_id INTEGER NOT NULL,item_name TEXT NOT NULL,qty REAL NOT NULL,unit TEXT NOT NULL,price REAL NOT NULL,total REAL NOT NULL)');
        await db.execute('CREATE TABLE customers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT NOT NULL DEFAULT "")');
        await db.execute('CREATE TABLE suppliers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT NOT NULL DEFAULT "")');
        await db.execute('CREATE TABLE purchases(id INTEGER PRIMARY KEY AUTOINCREMENT,supplier TEXT,date TEXT NOT NULL,total REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
        await db.execute('CREATE TABLE expenses(id INTEGER PRIMARY KEY AUTOINCREMENT,title TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL)');
        await db.execute('CREATE TABLE payments(id INTEGER PRIMARY KEY AUTOINCREMENT,customer TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE bills ADD COLUMN discount REAL NOT NULL DEFAULT 0');
          await db.execute('ALTER TABLE bills ADD COLUMN paid REAL NOT NULL DEFAULT 0');
          await db.execute('ALTER TABLE items ADD COLUMN category TEXT NOT NULL DEFAULT ""');
          await db.execute('CREATE TABLE IF NOT EXISTS customers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT NOT NULL DEFAULT "")');
          await db.execute('CREATE TABLE IF NOT EXISTS suppliers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT NOT NULL DEFAULT "")');
          await db.execute('CREATE TABLE IF NOT EXISTS purchases(id INTEGER PRIMARY KEY AUTOINCREMENT,supplier TEXT,date TEXT NOT NULL,total REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
          await db.execute('CREATE TABLE IF NOT EXISTS expenses(id INTEGER PRIMARY KEY AUTOINCREMENT,title TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL)');
          await db.execute('CREATE TABLE IF NOT EXISTS payments(id INTEGER PRIMARY KEY AUTOINCREMENT,customer TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
        }
        if (oldVersion < 3) {
          await db.execute('ALTER TABLE bills ADD COLUMN discount_percent REAL NOT NULL DEFAULT 0');
        }
      },
    );
    return _db!;
  }

  Future<List<Map<String, dynamic>>> rows(String table) async =>
      (await database).query(table, orderBy: 'id DESC');
  Future<List<Map<String, dynamic>>> items() async =>
      (await database).query('items', orderBy: 'name COLLATE NOCASE');

  Future<void> saveItem({int? id, required String name, required String unit,
    required double price, required double stock, String category = ''}) async {
    final db = await database;
    final values = {'name': name, 'unit': unit, 'price': price,
      'stock': stock, 'category': category};
    if (id == null) {
      await db.insert('items', values);
    } else {
      await db.update('items', values, where: 'id=?', whereArgs: [id]);
    }
  }

  Future<void> addStock(int id, double qty) async {
    await (await database).rawUpdate(
      'UPDATE items SET stock=stock+? WHERE id=?', [qty, id]);
  }

  Future<void> deleteItem(int id) async =>
      (await database).delete('items', where: 'id=?', whereArgs: [id]);

  Future<void> createBill({required String customer,
    required List<CartLine> cart, required double discount,
    required double discountPercent, required double paid}) async {
    final db = await database;
    final now = DateTime.now();
    final subtotal = cart.fold<double>(0, (s, e) => s + e.total);
    final total = (subtotal - discount).clamp(0, double.infinity).toDouble();
    final billNo = DateFormat('yyyyMMdd-HHmmss').format(now);
    await db.transaction((txn) async {
      for (final line in cart) {
        final found = await txn.query('items', columns: ['stock'],
          where: 'id=?', whereArgs: [line.id]);
        if (found.isEmpty || (found.first['stock'] as num).toDouble() < line.qty) {
          throw Exception('Not enough stock: ${line.name}');
        }
      }
      final billId = await txn.insert('bills', {
        'bill_no': billNo, 'customer': customer, 'date': now.toIso8601String(),
        'total': total, 'discount': discount, 'discount_percent': discountPercent, 'paid': paid,
      });
      for (final line in cart) {
        await txn.insert('bill_items', {
          'bill_id': billId, 'item_name': line.name, 'qty': line.qty,
          'unit': line.unit, 'price': line.price, 'total': line.total,
        });
        await txn.rawUpdate('UPDATE items SET stock=stock-? WHERE id=?',
          [line.qty, line.id]);
      }
    });
  }

  Future<List<Map<String, dynamic>>> billDetails(int id) async =>
      (await database).query('bill_items', where: 'bill_id=?', whereArgs: [id]);

  Future<void> addPerson(String table, String name, String phone) async =>
      (await database).insert(table, {'name': name, 'phone': phone});

  Future<void> addExpense(String title, double amount) async =>
      (await database).insert('expenses', {
        'title': title, 'amount': amount, 'date': DateTime.now().toIso8601String()});

  Future<void> addPayment(String customer, double amount, String note) async =>
      (await database).insert('payments', {
        'customer': customer, 'amount': amount, 'note': note,
        'date': DateTime.now().toIso8601String()});

  Future<void> addPurchase(String supplier, String note, double total) async =>
      (await database).insert('purchases', {
        'supplier': supplier, 'note': note, 'total': total,
        'date': DateTime.now().toIso8601String()});
}

class CartLine {
  final int id;
  final String name, unit;
  final double qty, price;
  CartLine({required this.id, required this.name, required this.unit,
    required this.qty, required this.price});
  double get total => qty * price;
}

class KamalApp extends StatelessWidget {
  const KamalApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Kamal Hardware Store',
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFB71C1C)),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFFB71C1C), foregroundColor: Colors.white),
      scaffoldBackgroundColor: const Color(0xFFFFF8F8),
      cardTheme: CardThemeData(color: Colors.white, elevation: 2),
    ),
    home: const HomePage(),
  );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int index = 0;
  int refreshVersion = 0;
  final labels = const ['Home', 'Stock', 'New Bill', 'History', 'More'];
  final icons = const [Icons.dashboard, Icons.inventory_2,
    Icons.point_of_sale, Icons.history, Icons.menu];
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text(shopName, style: TextStyle(fontSize: 16)),
      centerTitle: true),
    body: IndexedStack(index: index, children: [
      DashboardPage(key: ValueKey('dashboard-$refreshVersion')),
      InventoryPage(key: ValueKey('inventory-$refreshVersion')),
      const BillingPage(key: ValueKey('billing-page')),
      HistoryPage(key: ValueKey('history-$refreshVersion')),
      const MorePage(key: ValueKey('more-page')),
    ]),
    bottomNavigationBar: NavigationBar(
      selectedIndex: index,
      onDestinationSelected: (v) => setState(() {
        index = v;
        refreshVersion++;
      }),
      destinations: List.generate(5, (i) => NavigationDestination(
        icon: Icon(icons[i]), label: labels[i])),
    ),
  );
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}
class _DashboardPageState extends State<DashboardPage> {
  Future<Map<String, dynamic>> load() async {
    final db = await ShopDB.instance.database;
    final a = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM items')) ?? 0;
    final b = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM bills')) ?? 0;
    final s = await db.rawQuery('SELECT COALESCE(SUM(total),0) v FROM bills');
    final e = await db.rawQuery('SELECT COALESCE(SUM(amount),0) v FROM expenses');
    final low = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM items WHERE stock <= 5')) ?? 0;
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final td = await db.rawQuery("SELECT COALESCE(SUM(total),0) v FROM bills WHERE date(date)=?", [today]);
    return {'items': a, 'bills': b, 'low': low, 'today': (td.first['v'] as num).toDouble(),
      'sales': (s.first['v'] as num).toDouble(), 'expenses': (e.first['v'] as num).toDouble()};
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: load(),
    builder: (context, snap) {
      final d = snap.data ?? {};
      return ListView(padding: const EdgeInsets.all(14), children: [
        const Text('Store Dashboard', style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
        const SizedBox(height: 5),
        const Text('$shopAddress  |  $shopPhone'),
        const SizedBox(height: 15),
        Wrap(spacing: 10, runSpacing: 10, children: [
          stat('Items', '${d['items'] ?? 0}', Icons.inventory_2),
          stat('Bills', '${d['bills'] ?? 0}', Icons.receipt_long),
          stat('Total Sales', '${money.format(d['sales'] ?? 0)} PKR', Icons.payments),
          stat('Expenses', '${money.format(d['expenses'] ?? 0)} PKR', Icons.money_off),
          stat('Today Sales', '${money.format(d['today'] ?? 0)} PKR', Icons.today),
          stat('Low Stock Items', '${d['low'] ?? 0}', Icons.warning_amber),
        ]),
        const SizedBox(height: 18),
        const Text('Quick information', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const Text('Use the bottom menu to manage stock, create bills, review history and open business tools.'),
      ]);
    });
  Widget stat(String title, String value, IconData icon) => SizedBox(
    width: 155, child: Card(child: Padding(padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: const Color(0xFFB71C1C), size: 28),
        const SizedBox(height: 8), Text(title),
        Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      ]))));
}

class InventoryPage extends StatefulWidget {
  const InventoryPage({super.key});
  @override
  State<InventoryPage> createState() => _InventoryPageState();
}
class _InventoryPageState extends State<InventoryPage> {
  final search = TextEditingController();
  Future<void> refresh() async { if (mounted) setState(() {}); }
  Future<void> editItem([Map<String, dynamic>? item]) async {
    final name = TextEditingController(text: item?['name'] ?? '');
    final price = TextEditingController(text: item?['price']?.toString() ?? '');
    final stock = TextEditingController(text: item?['stock']?.toString() ?? '0');
    final category = TextEditingController(text: item?['category'] ?? '');
    String unit = item?['unit'] ?? 'PCS';
    await showDialog(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(title: Text(item == null ? 'Add Item' : 'Edit Item'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          field(name, 'Item Name'), field(category, 'Category'),
          field(price, 'Sale Price (PKR)', number: true),
          field(stock, 'Opening Stock', number: true),
          DropdownButtonFormField<String>(value: unit, decoration: const InputDecoration(labelText: 'Unit'),
            items: ['KG','PCS','Dozen','Meter','Foot'].map((u) => DropdownMenuItem(value: u, child: Text(u))).toList(),
            onChanged: (v) { if (v != null) setD(() => unit = v); }),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () async {
            final pr = double.tryParse(price.text), st = double.tryParse(stock.text);
            if (name.text.trim().isEmpty || pr == null || st == null || pr < 0 || st < 0) return;
            await ShopDB.instance.saveItem(id: item?['id'] as int?, name: name.text.trim(),
              unit: unit, price: pr, stock: st, category: category.text.trim());
            if (ctx.mounted) Navigator.pop(ctx);
            refresh();
          }, child: const Text('Save'))])));
  }
  Future<void> addStock(Map<String, dynamic> item) async {
    final c = TextEditingController();
    await showDialog(context: context, builder: (ctx) => AlertDialog(title: Text('Add Stock - ${item['name']}'),
      content: field(c, 'Quantity', number: true),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () async {
          final n = double.tryParse(c.text); if (n == null || n <= 0) return;
          await ShopDB.instance.addStock(item['id'] as int, n);
          if (ctx.mounted) Navigator.pop(ctx); refresh();
        }, child: const Text('Add'))]));
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    floatingActionButton: FloatingActionButton.extended(onPressed: () => editItem(),
      icon: const Icon(Icons.add), label: const Text('Add Item')),
    body: FutureBuilder<List<Map<String, dynamic>>>(future: ShopDB.instance.items(),
      builder: (context, snap) {
        final list = snap.data ?? [];
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final q = search.text.trim().toLowerCase();
        final filtered = list.where((x) => ('${x['name']} ${x['category']}').toLowerCase().contains(q)).toList();
        return Column(children: [
          Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 4), child: TextField(
            controller: search, onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search item or category', border: OutlineInputBorder()))),
          Expanded(child: list.isEmpty ? const Center(child: Text('No items. Add your first item.')) : filtered.isEmpty ? const Center(child: Text('No matching item found.')) : ListView.builder(padding: const EdgeInsets.only(bottom: 85),
          itemCount: filtered.length, itemBuilder: (ctx, i) {
            final x = filtered[i];
            final low = (x['stock'] as num).toDouble() <= 5;
            return Card(margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: ListTile(title: Text('${x['name']}'),
                subtitle: Text('Category: ${x['category']}  |  ${x['price']} PKR  |  Stock: ${x['stock']} ${x['unit']}${low ? '  •  LOW STOCK' : ''}'),
                trailing: PopupMenuButton<String>(onSelected: (v) async {
                  if (v == 'edit') await editItem(x);
                  if (v == 'stock') await addStock(x);
                  if (v == 'delete') {
                    await ShopDB.instance.deleteItem(x['id'] as int); refresh();
                  }
                }, itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'stock', child: Text('Add Stock')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ])));
          })),
        ]);
      }));
}

class BillingPage extends StatefulWidget {
  const BillingPage({super.key});
  @override
  State<BillingPage> createState() => _BillingPageState();
}
class _BillingPageState extends State<BillingPage> {
  final customer = TextEditingController(), qty = TextEditingController(text: '1'),
    discount = TextEditingController(text: '0'), paid = TextEditingController(text: '0');
  List<Map<String, dynamic>> items = [];
  final List<CartLine> cart = [];
  int? selected;
  Future<void> load() async { final r = await ShopDB.instance.items(); if (mounted) setState(() => items = r); }
  @override
  void initState() { super.initState(); load(); }
  double get subtotal => cart.fold(0, (s, e) => s + e.total);
  double get discountPercent => (double.tryParse(discount.text) ?? 0).clamp(0, 100).toDouble();
  double get discountAmount => subtotal * discountPercent / 100;
  double get total => (subtotal - discountAmount).clamp(0, double.infinity).toDouble();
  void add() {
    final id = selected, q = double.tryParse(qty.text);
    if (id == null || q == null || q <= 0) return;
    final item = items.firstWhere((e) => e['id'] == id);
    final inCart = cart.where((e) => e.id == id).fold<double>(0, (s,e) => s+e.qty);
    if (inCart + q > (item['stock'] as num).toDouble()) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Not enough stock'))); return;
    }
    setState(() { cart.add(CartLine(id: id, name: '${item['name']}', unit: '${item['unit']}',
      qty: q, price: (item['price'] as num).toDouble())); qty.text = '1'; });
  }
  Future<void> save() async {
    if (cart.isEmpty) return;
    final discPercent = double.tryParse(discount.text) ?? 0;
    final disc = subtotal * discPercent / 100;
    final p = double.tryParse(paid.text) ?? 0;
    if (discPercent < 0 || discPercent > 100 || p < 0 || p > total) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Check discount and paid amount'))); return;
    }
    try {
      await ShopDB.instance.createBill(customer: customer.text.trim(), cart: cart, discount: disc, discountPercent: discPercent, paid: p);
      if (!mounted) return;
      setState(() { cart.clear(); customer.clear(); discount.text = '0'; paid.text = '0'; selected = null; });
      await load();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bill saved successfully')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'))); }
  }
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(12), children: [
    const Text('Create New Bill', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
    field(customer, 'Customer Name / Phone'),
    const SizedBox(height: 10),
    DropdownButtonFormField<int>(value: selected, decoration: const InputDecoration(labelText: 'Select Item', border: OutlineInputBorder()),
      items: items.map((x) => DropdownMenuItem(value: x['id'] as int, child: Text('${x['name']} (${x['stock']} ${x['unit']})'))).toList(),
      onChanged: (v) => setState(() => selected = v)),
    const SizedBox(height: 10),
    Row(children: [Expanded(child: field(qty, 'Quantity', number: true)),
      const SizedBox(width: 8), FilledButton.icon(onPressed: add, icon: const Icon(Icons.add), label: const Text('Add'))]),
    const Divider(),
    const Text('Bill Items', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
    ...cart.asMap().entries.map((e) => Card(child: ListTile(
      title: Text(e.value.name), subtitle: Text('${e.value.qty} ${e.value.unit} × ${e.value.price} = ${money.format(e.value.total)}'),
      trailing: IconButton(icon: const Icon(Icons.delete), onPressed: () => setState(() => cart.removeAt(e.key)))))),
    field(discount, 'Discount (%)', number: true, onChanged: (_) => setState(() {})),
    Text('Discount Amount: ${money.format(discountAmount)} PKR'),
    field(paid, 'Amount Received (PKR)', number: true),
    const SizedBox(height: 8),
    Text('Subtotal: ${money.format(subtotal)} PKR'),
    Text('Grand Total: ${money.format(total)} PKR', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
    Text('Balance Due: ${money.format(total - (double.tryParse(paid.text) ?? 0))} PKR'),
    const SizedBox(height: 10),
    FilledButton.icon(onPressed: cart.isEmpty ? null : save, icon: const Icon(Icons.save), label: const Text('Save Bill')),
  ]);
}

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});
  @override
  State<HistoryPage> createState() => _HistoryPageState();
}
class _HistoryPageState extends State<HistoryPage> {
  final search = TextEditingController();
  Future<void> printBill(Map<String, dynamic> bill) async {
    final lines = await ShopDB.instance.billDetails(bill['id'] as int);
    final doc = pw.Document();
    doc.addPage(pw.Page(build: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text(shopName, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
      pw.Text(shopAddress), pw.Text('Phone: $shopPhone'), pw.Divider(),
      pw.Text('Bill: ${bill['bill_no']}'), pw.Text('Customer: ${bill['customer'] ?? ''}'),
      pw.Text('Date: ${bill['date']}'), pw.SizedBox(height: 10),
      pw.Table.fromTextArray(headers: ['Item','Qty','Price','Total'],
        data: lines.map((x) => [x['item_name'].toString(), x['qty'].toString(), x['price'].toString(), x['total'].toString()]).toList()),
      pw.SizedBox(height: 10), pw.Text('Discount: ${bill['discount_percent'] ?? 0}% (${bill['discount']} PKR)'),
      pw.Text('Grand Total: ${bill['total']} PKR', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
      pw.Text('Paid: ${bill['paid']} PKR'),
      pw.Text('Balance: ${((bill['total'] as num) - (bill['paid'] as num)).toStringAsFixed(2)} PKR'),
      pw.SizedBox(height: 20), pw.Text('Thank You!'),
    ])));
    await Printing.layoutPdf(onLayout: (_) async => doc.save());
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
    future: ShopDB.instance.rows('bills'), builder: (context, snap) {
      final data = snap.data ?? [];
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      final q = search.text.trim().toLowerCase();
      final filtered = data.where((b) => ('${b['bill_no']} ${b['customer'] ?? ''} ${b['date']}').toLowerCase().contains(q)).toList();
      return Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: TextField(
          controller: search, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search bill number or customer', border: OutlineInputBorder()))),
        Expanded(child: data.isEmpty ? const Center(child: Text('No bills yet.')) : filtered.isEmpty ? const Center(child: Text('No matching bill found.')) : ListView.builder(itemCount: filtered.length, itemBuilder: (ctx, i) {
        final b = filtered[i];
        return Card(child: ListTile(leading: const Icon(Icons.receipt),
          title: Text('Bill ${b['bill_no']}'),
          subtitle: Text('${b['customer'] ?? ''}\n${b['date']}\nPaid: ${money.format(b['paid'])}  |  Due: ${money.format((b['total'] as num) - (b['paid'] as num))} PKR'),
          isThreeLine: true, trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text('${money.format(b['total'])} PKR'),
            IconButton(onPressed: () => printBill(b), icon: const Icon(Icons.print, size: 20)),
          ])));
        })),
      ]);
    });
}

class MorePage extends StatelessWidget {
  const MorePage({super.key});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(12), children: [
    const Text('Business Tools', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
    tool(context, 'Customers', Icons.people, 'customers'),
    tool(context, 'Suppliers', Icons.local_shipping, 'suppliers'),
    tool(context, 'Record Purchase', Icons.shopping_cart, 'purchase'),
    tool(context, 'Record Expense', Icons.money_off, 'expense'),
    tool(context, 'Receive Customer Payment', Icons.payments, 'payment'),
    tool(context, 'Reports', Icons.bar_chart, 'reports'),
    const Divider(), const Text(shopName, style: TextStyle(fontWeight: FontWeight.bold)),
    const Text('$shopAddress\nPhone: $shopPhone'),
  ]);
  Widget tool(BuildContext context, String title, IconData icon, String type) =>
    Card(child: ListTile(leading: Icon(icon, color: const Color(0xFFB71C1C)),
      title: Text(title), trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ToolPage(type: type, title: title)))));
}

class ToolPage extends StatefulWidget {
  final String type, title;
  const ToolPage({super.key, required this.type, required this.title});
  @override
  State<ToolPage> createState() => _ToolPageState();
}
class _ToolPageState extends State<ToolPage> {
  final name = TextEditingController(), phone = TextEditingController(),
    amount = TextEditingController(), note = TextEditingController();
  Future<void> save() async {
    final v = double.tryParse(amount.text);
    if (widget.type == 'customers' || widget.type == 'suppliers') {
      if (name.text.trim().isEmpty) return;
      await ShopDB.instance.addPerson(widget.type, name.text.trim(), phone.text.trim());
    } else if (widget.type == 'expense') {
      if (name.text.trim().isEmpty || v == null || v <= 0) return;
      await ShopDB.instance.addExpense(name.text.trim(), v);
    } else if (widget.type == 'purchase') {
      if (v == null || v <= 0) return;
      await ShopDB.instance.addPurchase(name.text.trim(), note.text.trim(), v);
    } else if (widget.type == 'payment') {
      if (name.text.trim().isEmpty || v == null || v <= 0) return;
      await ShopDB.instance.addPayment(name.text.trim(), v, note.text.trim());
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved successfully')));
      name.clear(); phone.clear(); amount.clear(); note.clear(); setState(() {});
    }
  }
  @override
  Widget build(BuildContext context) {
    if (widget.type == 'reports') return Scaffold(appBar: AppBar(title: Text(widget.title)),
      body: FutureBuilder<Map<String, double>>(future: report(), builder: (ctx, snap) {
        final r = snap.data ?? {};
        return ListView(padding: const EdgeInsets.all(16), children: [
          reportRow('Today Sales', r['today'] ?? 0),
          reportRow('This Week Sales', r['week'] ?? 0),
          reportRow('This Month Sales', r['month'] ?? 0),
          reportRow('All-Time Sales', r['sales'] ?? 0),
          reportRow('Expenses', r['expenses'] ?? 0),
          reportRow('Purchases', r['purchases'] ?? 0),
          reportRow('Payments Received', r['payments'] ?? 0),
          reportRow('Estimated Balance (Sales - Expenses)', (r['sales'] ?? 0) - (r['expenses'] ?? 0)),
        ]);
      }));
    return Scaffold(appBar: AppBar(title: Text(widget.title)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (widget.type == 'customers' || widget.type == 'suppliers') ...[
          field(name, 'Name'), field(phone, 'Phone'),
        ] else ...[
          field(name, widget.type == 'expense' ? 'Expense Title' : widget.type == 'payment' ? 'Customer Name' : 'Supplier Name'),
          field(amount, 'Amount (PKR)', number: true),
          if (widget.type == 'purchase' || widget.type == 'payment') field(note, 'Note'),
        ],
        const SizedBox(height: 12),
        FilledButton(onPressed: save, child: const Text('Save')),
        const SizedBox(height: 20),
        if (widget.type == 'customers' || widget.type == 'suppliers')
          FutureBuilder<List<Map<String, dynamic>>>(future: ShopDB.instance.rows(widget.type),
            builder: (ctx, snap) => Column(children: (snap.data ?? []).map((x) =>
              ListTile(title: Text('${x['name']}'), subtitle: Text('${x['phone']}'))).toList())),
      ]));
  }
  Future<Map<String, double>> report() async {
    final db = await ShopDB.instance.database;
    Future<double> sum(String table, String column) async {
      final r = await db.rawQuery('SELECT COALESCE(SUM($column),0) v FROM $table');
      return (r.first['v'] as num).toDouble();
    }
    final now = DateTime.now();
    final today = DateFormat('yyyy-MM-dd').format(now);
    final weekStart = DateFormat('yyyy-MM-dd').format(now.subtract(Duration(days: now.weekday - 1)));
    final monthStart = DateFormat('yyyy-MM-01').format(now);
    Future<double> salesSince(String date) async {
      final r = await db.rawQuery('SELECT COALESCE(SUM(total),0) v FROM bills WHERE date(date) >= ?', [date]);
      return (r.first['v'] as num).toDouble();
    }
    final todayRow = await db.rawQuery('SELECT COALESCE(SUM(total),0) v FROM bills WHERE date(date)=?', [today]);
    return {'sales': await sum('bills','total'), 'expenses': await sum('expenses','amount'),
      'purchases': await sum('purchases','total'), 'payments': await sum('payments','amount'),
      'today': (todayRow.first['v'] as num).toDouble(), 'week': await salesSince(weekStart),
      'month': await salesSince(monthStart)};
  }
  Widget reportRow(String label, double value) => Card(child: ListTile(
    title: Text(label), trailing: Text('${money.format(value)} PKR',
      style: const TextStyle(fontWeight: FontWeight.bold))));
}

Widget field(TextEditingController c, String label, {bool number = false, ValueChanged<String>? onChanged}) =>
  Padding(padding: const EdgeInsets.only(bottom: 10),
    child: TextField(controller: c, onChanged: onChanged,
      keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())));
