
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:crypto/crypto.dart';
import 'dart:convert';

const shopName = "Kamal Khan & Brother's Hardware Store";
const shopAddress = 'Sabzi Gali, Wana';
const shopPhone = '0307-7757530';
const red = Color(0xFFB71C1C);
final money = NumberFormat('#,##0.00');

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DB.instance.open();
  runApp(const App());
}

class DB {
  DB._();
  static final instance = DB._();
  Database? database;

  Future<void> open() async {
    final root = await getDatabasesPath();
    database = await openDatabase(
      p.join(root, 'kamal_hardware.db'),
      version: 3,
      onCreate: (d, v) async {
        await d.execute('CREATE TABLE items(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,unit TEXT NOT NULL,price REAL NOT NULL,stock REAL NOT NULL,category TEXT NOT NULL DEFAULT "",cost_price REAL NOT NULL DEFAULT 0)');
        await d.execute('CREATE TABLE bills(id INTEGER PRIMARY KEY AUTOINCREMENT,bill_no TEXT NOT NULL,customer TEXT,date TEXT NOT NULL,total REAL NOT NULL,discount REAL NOT NULL DEFAULT 0,paid REAL NOT NULL DEFAULT 0)');
        await d.execute('CREATE TABLE bill_items(id INTEGER PRIMARY KEY AUTOINCREMENT,bill_id INTEGER NOT NULL,item_name TEXT NOT NULL,qty REAL NOT NULL,unit TEXT NOT NULL,price REAL NOT NULL,total REAL NOT NULL,cost_price REAL NOT NULL DEFAULT 0)');
        await _extras(d);
      },
      onUpgrade: (d, old, v) async {
        if (old < 2) {
          await d.execute('ALTER TABLE bills ADD COLUMN discount REAL NOT NULL DEFAULT 0');
          await d.execute('ALTER TABLE bills ADD COLUMN paid REAL NOT NULL DEFAULT 0');
          await d.execute('ALTER TABLE items ADD COLUMN category TEXT NOT NULL DEFAULT ""');
        }
        if (old < 3) {
          await d.execute('ALTER TABLE items ADD COLUMN cost_price REAL NOT NULL DEFAULT 0');
          await d.execute('ALTER TABLE bill_items ADD COLUMN cost_price REAL NOT NULL DEFAULT 0');
        }
        await _extras(d);
      },
    );
  }

  static Future<void> _extras(DatabaseExecutor d) async {
    await d.execute('CREATE TABLE IF NOT EXISTS customers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT NOT NULL DEFAULT "")');
    await d.execute('CREATE TABLE IF NOT EXISTS suppliers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT NOT NULL DEFAULT "")');
    await d.execute('CREATE TABLE IF NOT EXISTS purchases(id INTEGER PRIMARY KEY AUTOINCREMENT,supplier TEXT,date TEXT NOT NULL,total REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
    await d.execute('CREATE TABLE IF NOT EXISTS expenses(id INTEGER PRIMARY KEY AUTOINCREMENT,title TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL)');
    await d.execute('CREATE TABLE IF NOT EXISTS payments(id INTEGER PRIMARY KEY AUTOINCREMENT,customer TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
    await d.execute('CREATE TABLE IF NOT EXISTS supplier_payments(id INTEGER PRIMARY KEY AUTOINCREMENT,supplier TEXT NOT NULL,date TEXT NOT NULL,amount REAL NOT NULL,note TEXT NOT NULL DEFAULT "")');
    await d.execute('CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY,value TEXT NOT NULL)');
  }

  Future<List<Map<String, Object?>>> items() =>
      database!.query('items', orderBy: 'name COLLATE NOCASE');

  Future<List<Map<String, Object?>>> rows(String t) =>
      database!.query(t, orderBy: 'id DESC');

  Future<void> saveItem(
    int? id,
    String name,
    String unit,
    double price,
    double cost,
    double stock,
    String category,
  ) async {
    final v = {
      'name': name,
      'unit': unit,
      'price': price,
      'cost_price': cost,
      'stock': stock,
      'category': category
    };
    if (id == null) {
      await database!.insert('items', v);
    } else {
      await database!.update('items', v, where: 'id=?', whereArgs: [id]);
    }
  }

  Future<void> purchase(
      String supplier, List<BuyLine> lines, String note) async {
    if (lines.isEmpty) throw Exception('Add purchase items');
    await database!.transaction((t) async {
      final total = lines.fold<double>(0, (s, x) => s + x.qty * x.cost);
      await t.insert('purchases', {
        'supplier': supplier,
        'date': DateTime.now().toIso8601String(),
        'total': total,
        'note': note
      });
      for (final x in lines) {
        await t.rawUpdate(
          'UPDATE items SET stock=stock+?,cost_price=? WHERE id=?',
          [x.qty, x.cost, x.id],
        );
      }
    });
  }

  Future<void> bill(
      String customer, List<CartLine> lines, double discount, double paid) async {
    final subtotal = lines.fold<double>(0, (s, x) => s + x.qty * x.price);
    final now = DateTime.now();

    if (lines.isEmpty) throw Exception('Cart is empty');
    if (discount < 0 || discount > subtotal) {
      throw Exception('Invalid discount');
    }
    if (paid < 0 || paid > subtotal - discount) {
      throw Exception('Invalid paid amount');
    }

    await database!.transaction((t) async {
      for (final x in lines) {
        final r = await t.query(
          'items',
          columns: ['stock'],
          where: 'id=?',
          whereArgs: [x.id],
        );
        if (r.isEmpty || (r.first['stock'] as num).toDouble() < x.qty) {
          throw Exception('Not enough stock: ${x.name}');
        }
      }

      final id = await t.insert('bills', {
        'bill_no': DateFormat('yyyyMMdd-HHmmss-SSS').format(now),
        'customer': customer,
        'date': now.toIso8601String(),
        'total': subtotal - discount,
        'discount': discount,
        'paid': paid
      });

      for (final x in lines) {
        await t.insert('bill_items', {
          'bill_id': id,
          'item_name': x.name,
          'qty': x.qty,
          'unit': x.unit,
          'price': x.price,
          'total': x.qty * x.price,
          'cost_price': x.cost
        });
        await t.rawUpdate(
          'UPDATE items SET stock=stock-? WHERE id=?',
          [x.qty, x.id],
        );
      }
    });
  }

  Future<void> addRecord(String table, Map<String, Object?> values) async {
    await database!.insert(table, values);
  }

  Future<String?> setting(String key) async {
    final r = await database!.query(
      'settings',
      where: 'key=?',
      whereArgs: [key],
    );
    return r.isEmpty ? null : r.first['value'] as String;
  }

  Future<void> setSetting(String key, String value) async {
    await database!.insert(
      'settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}

class CartLine {
  final int id;
  final String name, unit;
  final double qty, price, cost;
  const CartLine(
      this.id, this.name, this.unit, this.qty, this.price, this.cost);
  double get total => qty * price;
}

class BuyLine {
  final int id;
  final String name;
  final double qty, cost;
  const BuyLine(this.id, this.name, this.qty, this.cost);
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext c) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Kamal Hardware',
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: red),
          appBarTheme: const AppBarTheme(
            backgroundColor: red,
            foregroundColor: Colors.white,
          ),
        ),
        home: const Home(),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;

  Widget page() {
    switch (tab) {
      case 0:
        return const Dashboard(key: ValueKey('dashboard'));
      case 1:
        return const Stock(key: ValueKey('stock'));
      case 2:
        return const NewBill(key: ValueKey('bill'));
      case 3:
        return const History(key: ValueKey('history'));
      default:
        return const Tools(key: ValueKey('tools'));
    }
  }

  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(
          title: const Text(shopName, style: TextStyle(fontSize: 16)),
        ),
        body: page(),
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (v) => setState(() => tab = v),
          destinations: const [
            NavigationDestination(
                icon: Icon(Icons.dashboard), label: 'Home'),
            NavigationDestination(
                icon: Icon(Icons.inventory), label: 'Stock'),
            NavigationDestination(
                icon: Icon(Icons.point_of_sale), label: 'Bill'),
            NavigationDestination(
                icon: Icon(Icons.history), label: 'History'),
            NavigationDestination(icon: Icon(Icons.menu), label: 'More'),
          ],
        ),
      );
}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  late Future<List<double>> future;

  @override
  void initState() {
    super.initState();
    future = data();
  }

  Future<List<double>> data() async {
    final d = DB.instance.database!;
    Future<double> q(String sql) async {
      final r = await d.rawQuery(sql);
      return (r.first.values.first as num).toDouble();
    }

    return [
      await q('SELECT COUNT(*) FROM items'),
      await q('SELECT COUNT(*) FROM bills'),
      await q('SELECT COALESCE(SUM(total),0) FROM bills'),
      await q('SELECT COALESCE(SUM(amount),0) FROM expenses'),
      await q('SELECT COUNT(*) FROM items WHERE stock<=5'),
    ];
  }

  Future<void> refresh() async {
    setState(() => future = data());
    await future;
  }

  @override
  Widget build(BuildContext c) => RefreshIndicator(
        onRefresh: refresh,
        child: FutureBuilder<List<double>>(
          future: future,
          builder: (c, s) {
            final x = s.data ?? [0, 0, 0, 0, 0];
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(14),
              children: [
                const Text('Store Dashboard',
                    style:
                        TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                const Text('$shopAddress | $shopPhone'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _tile('Items', '${x[0]}'),
                    _tile('Bills', '${x[1]}'),
                    _tile('Sales', '${money.format(x[2])} PKR'),
                    _tile('Expenses', '${money.format(x[3])} PKR'),
                    _tile('Low Stock', '${x[4]}'),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                    'Profit is available in the password-protected report in More.'),
                const SizedBox(height: 8),
                const Text('Pull down to refresh dashboard.'),
              ],
            );
          },
        ),
      );

  Widget _tile(String a, String b) => SizedBox(
        width: 155,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a),
                Text(b,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ),
      );
}

class Stock extends StatefulWidget {
  const Stock({super.key});
  @override
  State<Stock> createState() => _StockState();
}

class _StockState extends State<Stock> {
  final search = TextEditingController();
  late Future<List<Map<String, Object?>>> future;

  @override
  void initState() {
    super.initState();
    future = DB.instance.items();
  }

  Future<void> refresh() async {
    setState(() => future = DB.instance.items());
    await future;
  }

  Future<void> edit([Map<String, Object?>? x]) async {
    final n = TextEditingController(text: '${x?['name'] ?? ''}');
    final cat = TextEditingController(text: '${x?['category'] ?? ''}');
    final sale = TextEditingController(text: '${x?['price'] ?? ''}');
    final cost =
        TextEditingController(text: '${x?['cost_price'] ?? 0}');
    final stock = TextEditingController(text: '${x?['stock'] ?? 0}');
    String unit = '${x?['unit'] ?? 'PCS'}';
    const units = ['KG', 'PCS', 'Dozen', 'Meter', 'Foot', 'Box'];

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, sd) => AlertDialog(
          title: Text(x == null ? 'Add Item' : 'Edit Item'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                field(n, 'Item name'),
                field(cat, 'Category'),
                field(sale, 'Sale price', num: true),
                field(cost, 'Purchase cost', num: true),
                field(stock, 'Stock', num: true),
                DropdownButtonFormField<String>(
                  value: unit,
                  items: units
                      .map((u) =>
                          DropdownMenuItem(value: u, child: Text(u)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) sd(() => unit = v);
                  },
                  decoration: const InputDecoration(labelText: 'Unit'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final a = double.tryParse(sale.text);
                final b = double.tryParse(cost.text);
                final q = double.tryParse(stock.text);
                if (n.text.trim().isEmpty ||
                    a == null ||
                    b == null ||
                    q == null ||
                    a < 0 ||
                    b < 0 ||
                    q < 0) {
                  return;
                }
                await DB.instance.saveItem(
                  x?['id'] as int?,
                  n.text.trim(),
                  unit,
                  a,
                  b,
                  q,
                  cat.text.trim(),
                );
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) await refresh();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext c) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: TextField(
              controller: search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search item or category',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: refresh,
              child: FutureBuilder<List<Map<String, Object?>>>(
                future: future,
                builder: (c, s) {
                  if (!s.hasData) {
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        SizedBox(
                            height: 180,
                            child: Center(child: CircularProgressIndicator()))
                      ],
                    );
                  }
                  final list = s.data!
                      .where((x) =>
                          '${x['name']} ${x['category']}'
                              .toLowerCase()
                              .contains(search.text.toLowerCase()))
                      .toList();

                  if (list.isEmpty) {
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        SizedBox(
                            height: 180,
                            child: Center(child: Text('No items found')))
                      ],
                    );
                  }

                  return ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: list
                        .map(
                          (x) => Card(
                            child: ListTile(
                              title: Text('${x['name']}'),
                              subtitle: Text(
                                  'Stock ${x['stock']} ${x['unit']} | Sale ${x['price']} | Cost ${x['cost_price']}'),
                              trailing: PopupMenuButton<String>(
                                onSelected: (v) async {
                                  if (v == 'edit') await edit(x);
                                  if (v == 'delete') {
                                    await DB.instance.database!.delete(
                                      'items',
                                      where: 'id=?',
                                      whereArgs: [x['id']],
                                    );
                                    if (mounted) await refresh();
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                      value: 'edit', child: Text('Edit')),
                                  PopupMenuItem(
                                      value: 'delete', child: Text('Delete')),
                                ],
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton.icon(
              onPressed: () => edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add Item'),
            ),
          ),
        ],
      );
}

class NewBill extends StatefulWidget {
  const NewBill({super.key});
  @override
  State<NewBill> createState() => _NewBillState();
}

class _NewBillState extends State<NewBill> {
  final customer = TextEditingController();
  final qty = TextEditingController(text: '1');
  final discount = TextEditingController(text: '0');
  final paid = TextEditingController(text: '0');
  List<Map<String, Object?>> items = [];
  final cart = <CartLine>[];
  int? selected;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final result = await DB.instance.items();
    if (!mounted) return;
    setState(() {
      items = result;
      loading = false;
      if (selected != null &&
          !items.any((x) => x['id'] == selected)) {
        selected = null;
      }
    });
  }

  double get sub => cart.fold(0, (s, x) => s + x.total);
  double get disc => double.tryParse(discount.text) ?? 0;
  double get total => sub - disc;

  void add() {
    final id = selected;
    final q = double.tryParse(qty.text);
    if (id == null || q == null || q <= 0) return;
    final x = items.firstWhere((e) => e['id'] == id);
    final used = cart
        .where((e) => e.id == id)
        .fold<double>(0, (s, e) => s + e.qty);
    if (used + q > (x['stock'] as num).toDouble()) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Not enough stock')));
      return;
    }
    setState(() {
      cart.add(CartLine(
        id,
        '${x['name']}',
        '${x['unit']}',
        q,
        (x['price'] as num).toDouble(),
        (x['cost_price'] as num).toDouble(),
      ));
      qty.text = '1';
    });
  }

  Future<void> save() async {
    final pmt = double.tryParse(paid.text) ?? 0;
    if (cart.isEmpty || disc < 0 || disc > sub || pmt < 0 || pmt > total) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Check discount and paid amount')));
      return;
    }
    try {
      await DB.instance.bill(customer.text.trim(), cart, disc, pmt);
      if (!mounted) return;
      setState(() {
        cart.clear();
        customer.clear();
        discount.text = '0';
        paid.text = '0';
        selected = null;
      });
      await load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bill saved successfully')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext c) => RefreshIndicator(
        onRefresh: load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(12),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('New Bill',
                      style:
                          TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
                ),
                IconButton(
                  onPressed: load,
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Refresh items',
                ),
              ],
            ),
            field(customer, 'Customer name / phone'),
            if (loading)
              const LinearProgressIndicator()
            else
              DropdownButtonFormField<int>(
                value: selected,
                decoration: const InputDecoration(
                    labelText: 'Select item',
                    border: OutlineInputBorder()),
                items: items
                    .map((x) => DropdownMenuItem(
                          value: x['id'] as int,
                          child: Text(
                              '${x['name']} (${x['stock']} ${x['unit']})'),
                        ))
                    .toList(),
                onChanged: (v) => setState(() => selected = v),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: field(qty, 'Quantity', num: true)),
                const SizedBox(width: 8),
                FilledButton(onPressed: add, child: const Text('Add')),
              ],
            ),
            ...cart.asMap().entries.map(
                  (e) => Card(
                    child: ListTile(
                      title: Text(e.value.name),
                      subtitle: Text(
                          '${e.value.qty} ${e.value.unit} × ${e.value.price} = ${money.format(e.value.total)}'),
                      trailing: IconButton(
                        onPressed: () =>
                            setState(() => cart.removeAt(e.key)),
                        icon: const Icon(Icons.delete),
                      ),
                    ),
                  ),
                ),
            field(discount, 'Discount PKR',
                num: true, changed: (_) => setState(() {})),
            field(paid, 'Paid PKR',
                num: true, changed: (_) => setState(() {})),
            Text('Subtotal ${money.format(sub)} PKR'),
            Text(
              'Total ${money.format(total)} PKR',
              style: const TextStyle(
                  fontSize: 20, fontWeight: FontWeight.bold),
            ),
            Text(
                'Due ${money.format(total - (double.tryParse(paid.text) ?? 0))} PKR'),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: cart.isEmpty ? null : save,
              child: const Text('Save Bill'),
            ),
          ],
        ),
      );
}

class History extends StatefulWidget {
  const History({super.key});
  @override
  State<History> createState() => _HistoryState();
}

class _HistoryState extends State<History> {
  late Future<List<Map<String, Object?>>> future;

  @override
  void initState() {
    super.initState();
    future = DB.instance.rows('bills');
  }

  Future<void> refresh() async {
    setState(() => future = DB.instance.rows('bills'));
    await future;
  }

  Future<void> printBill(Map<String, Object?> b) async {
    final lines = await DB.instance.database!.query(
      'bill_items',
      where: 'bill_id=?',
      whereArgs: [b['id']],
    );
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        build: (c) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(shopName,
                style: pw.TextStyle(
                    fontSize: 16, fontWeight: pw.FontWeight.bold)),
            pw.Text(shopAddress),
            pw.Text(shopPhone),
            pw.Text('Bill ${b['bill_no']}'),
            pw.Text('Customer ${b['customer'] ?? ''}'),
            pw.Table.fromTextArray(
              headers: ['Item', 'Qty', 'Rate', 'Total'],
              data: lines
                  .map((x) => [
                        '${x['item_name']}',
                        '${x['qty']} ${x['unit']}',
                        '${x['price']}',
                        '${x['total']}'
                      ])
                  .toList(),
            ),
            pw.Text('Discount ${b['discount']} PKR'),
            pw.Text('Total ${b['total']} PKR'),
            pw.Text('Paid ${b['paid']} PKR'),
            pw.Text(
                'Due ${((b['total'] as num).toDouble() - (b['paid'] as num).toDouble()).toStringAsFixed(2)} PKR'),
            pw.Text('Thank you'),
          ],
        ),
      ),
    );
    await Printing.layoutPdf(onLayout: (_) => doc.save());
  }

  @override
  Widget build(BuildContext c) => RefreshIndicator(
        onRefresh: refresh,
        child: FutureBuilder<List<Map<String, Object?>>>(
          future: future,
          builder: (c, s) {
            if (!s.hasData) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(
                      height: 180,
                      child: Center(child: CircularProgressIndicator()))
                ],
              );
            }
            if (s.data!.isEmpty) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(
                      height: 180,
                      child: Center(child: Text('No bills yet')))
                ],
              );
            }
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: s.data!
                  .map(
                    (b) => Card(
                      child: ListTile(
                        title: Text('Bill ${b['bill_no']}'),
                        subtitle: Text(
                            '${b['customer'] ?? ''}\n${b['date']}\nTotal: ${b['total']} PKR | Paid: ${b['paid']} PKR'),
                        isThreeLine: true,
                        trailing: IconButton(
                          icon: const Icon(Icons.print),
                          onPressed: () => printBill(b),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            );
          },
        ),
      );
}

class Tools extends StatelessWidget {
  const Tools({super.key});

  @override
  Widget build(BuildContext c) => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _link(c, 'Customers', 'customers'),
          _link(c, 'Suppliers', 'suppliers'),
          _link(c, 'Purchase entry (stock increases)', 'purchase'),
          _link(c, 'Customer receipt', 'receipt'),
          _link(c, 'Supplier payment', 'supplier'),
          _link(c, 'Expense', 'expense'),
          _link(c, 'Sales reports', 'reports'),
          _link(c, 'Daily sales and profit report', 'daily'),
          _link(c, 'Private profit report', 'private'),
        ],
      );

  Widget _link(BuildContext c, String title, String type) => Card(
        child: ListTile(
          title: Text(title),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            c,
            MaterialPageRoute(
                builder: (_) => ToolPage(title: title, type: type)),
          ),
        ),
      );
}

class ToolPage extends StatefulWidget {
  final String title, type;
  const ToolPage({super.key, required this.title, required this.type});

  @override
  State<ToolPage> createState() => _ToolPageState();
}

class _ToolPageState extends State<ToolPage> {
  final name = TextEditingController();
  final phone = TextEditingController();
  final amount = TextEditingController();
  final note = TextEditingController();
  final pin = TextEditingController();
  final qty = TextEditingController(text: '1');
  final cost = TextEditingController();

  List<Map<String, Object?>> items = [];
  final lines = <BuyLine>[];
  int? selected;
  bool unlocked = false;
  DateTime reportDate = DateTime.now();

  @override
  void initState() {
    super.initState();
    if (widget.type == 'purchase') load();
  }

  Future<void> load() async {
    final result = await DB.instance.items();
    if (!mounted) return;
    setState(() => items = result);
  }

  String hash(String s) =>
      sha256.convert(utf8.encode(s)).toString();

  Future<void> save() async {
    final n = name.text.trim();
    final v = double.tryParse(amount.text);

    try {
      if (widget.type == 'customers' || widget.type == 'suppliers') {
        if (n.isEmpty) return;
        await DB.instance.addRecord(
          widget.type,
          {'name': n, 'phone': phone.text},
        );
      }

      if (widget.type == 'expense') {
        if (n.isEmpty || v == null || v <= 0) return;
        await DB.instance.addRecord('expenses', {
          'title': n,
          'amount': v,
          'date': DateTime.now().toIso8601String()
        });
      }

      if (widget.type == 'receipt') {
        if (n.isEmpty || v == null || v <= 0) return;
        await DB.instance.addRecord('payments', {
          'customer': n,
          'amount': v,
          'note': note.text,
          'date': DateTime.now().toIso8601String()
        });
      }

      if (widget.type == 'supplier') {
        if (n.isEmpty || v == null || v <= 0) return;
        await DB.instance.addRecord('supplier_payments', {
          'supplier': n,
          'amount': v,
          'note': note.text,
          'date': DateTime.now().toIso8601String()
        });
      }

      if (widget.type == 'purchase') {
        if (n.isEmpty) {
          throw Exception('Enter supplier name');
        }
        await DB.instance.purchase(n, lines, note.text);
        lines.clear();
      }

      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Saved successfully')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> unlock() async {
    final saved = await DB.instance.setting('profit_pin');
    if (saved == null) {
      await setPin();
      return;
    }
    if (hash(pin.text) == saved) {
      setState(() => unlocked = true);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Wrong password')));
    }
  }

  Future<void> setPin() async {
    final a = TextEditingController();
    final b = TextEditingController();

    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Set report password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            field(a, 'New password'),
            field(b, 'Confirm password'),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () async {
              if (a.text.length < 4 || a.text != b.text) return;
              await DB.instance.setSetting('profit_pin', hash(a.text));
              if (c.mounted) Navigator.pop(c);
              if (mounted) setState(() => unlocked = true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<List<double>> report() async {
    final d = DB.instance.database!;

    Future<double> q(String sql) async {
      final r = await d.rawQuery(sql);
      return (r.first.values.first as num).toDouble();
    }

    final sales =
        await q('SELECT COALESCE(SUM(total),0) FROM bills');
    final costs = await q(
        'SELECT COALESCE(SUM(qty*cost_price),0) FROM bill_items');
    final expenses =
        await q('SELECT COALESCE(SUM(amount),0) FROM expenses');

    return [sales, costs, expenses, sales - costs - expenses];
  }

  Future<List<double>> dailyReport() async {
    final d = DB.instance.database!;
    final start = DateTime(
        reportDate.year, reportDate.month, reportDate.day);
    final end = start.add(const Duration(days: 1));

    final from = start.toIso8601String();
    final to = end.toIso8601String();

    Future<double> q(String sql, List<Object?> args) async {
      final r = await d.rawQuery(sql, args);
      return (r.first.values.first as num).toDouble();
    }

    final sales = await q(
      'SELECT COALESCE(SUM(total),0) FROM bills WHERE date>=? AND date<?',
      [from, to],
    );

    final costs = await q(
      'SELECT COALESCE(SUM(bi.qty*bi.cost_price),0) FROM bill_items bi INNER JOIN bills b ON bi.bill_id=b.id WHERE b.date>=? AND b.date<?',
      [from, to],
    );

    final expenses = await q(
      'SELECT COALESCE(SUM(amount),0) FROM expenses WHERE date>=? AND date<?',
      [from, to],
    );

    final count = await q(
      'SELECT COUNT(*) FROM bills WHERE date>=? AND date<?',
      [from, to],
    );

    return [sales, costs, expenses, sales - costs - expenses, count];
  }

  Future<void> chooseDate() async {
    final selectedDate = await showDatePicker(
      context: context,
      initialDate: reportDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (selectedDate != null && mounted) {
      setState(() => reportDate = selectedDate);
    }
  }

  Widget reportCard(String title, double value) => Card(
        child: ListTile(
          title: Text(title),
          trailing: Text('${money.format(value)} PKR',
              style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      );

  @override
  Widget build(BuildContext c) {
    if (widget.type == 'private' && !unlocked) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            field(pin, 'Password'),
            FilledButton(
                onPressed: unlock, child: const Text('Unlock')),
          ],
        ),
      );
    }

    if (widget.type == 'daily') {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: FutureBuilder<List<double>>(
          key: ValueKey(reportDate.toIso8601String()),
          future: dailyReport(),
          builder: (c, s) {
            final x = s.data ?? [0, 0, 0, 0, 0];
            return ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Card(
                  child: ListTile(
                    title: const Text('Selected date'),
                    subtitle: Text(
                        DateFormat('dd MMMM yyyy').format(reportDate)),
                    trailing: IconButton(
                      onPressed: chooseDate,
                      icon: const Icon(Icons.calendar_month),
                    ),
                  ),
                ),
                reportCard('Total sales', x[0]),
                reportCard('Cost of sold items', x[1]),
                reportCard('Expenses', x[2]),
                reportCard('Estimated net profit', x[3]),
                reportCard('Number of bills', x[4]),
                const Padding(
                  padding: EdgeInsets.all(10),
                  child: Text(
                    'Note: Profit is estimated from the purchase cost saved with each bill, minus recorded expenses. Older bills without recorded purchase cost may show incomplete profit.',
                  ),
                ),
              ],
            );
          },
        ),
      );
    }

    if (widget.type == 'private' || widget.type == 'reports') {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: FutureBuilder<List<double>>(
          future: report(),
          builder: (c, s) {
            final x = s.data ?? [0, 0, 0, 0];
            return ListView(
              padding: const EdgeInsets.all(12),
              children: [
                reportCard('Sales', x[0]),
                if (widget.type == 'private') ...[
                  reportCard('Recorded cost of goods', x[1]),
                  reportCard('Expenses', x[2]),
                  reportCard('Estimated net profit', x[3]),
                  FilledButton(
                    onPressed: setPin,
                    child: const Text('Change password'),
                  ),
                ],
                if (widget.type == 'reports')
                  reportCard('Expenses', x[2]),
                const Padding(
                  padding: EdgeInsets.all(10),
                  child: Text(
                    'Note: Older bills may not contain purchase cost, so historical profit may be incomplete.',
                  ),
                ),
              ],
            );
          },
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (widget.type == 'customers' ||
              widget.type == 'suppliers') ...[
            field(name, 'Name'),
            field(phone, 'Phone'),
          ],
          if (widget.type == 'expense' ||
              widget.type == 'receipt' ||
              widget.type == 'supplier') ...[
            field(name, 'Name / title'),
            field(amount, 'Amount PKR', num: true),
            field(note, 'Note'),
          ],
          if (widget.type == 'purchase') ...[
            field(name, 'Supplier name'),
            DropdownButtonFormField<int>(
              value: selected,
              items: items
                  .map((x) => DropdownMenuItem(
                        value: x['id'] as int,
                        child: Text('${x['name']}'),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => selected = v),
              decoration:
                  const InputDecoration(labelText: 'Item'),
            ),
            field(qty, 'Quantity', num: true),
            field(cost, 'Unit purchase cost', num: true),
            FilledButton(
              onPressed: () {
                final id = selected;
                final q = double.tryParse(qty.text);
                final co = double.tryParse(cost.text);
                if (id == null ||
                    q == null ||
                    co == null ||
                    q <= 0 ||
                    co < 0) {
                  return;
                }
                final x = items.firstWhere((e) => e['id'] == id);
                setState(() {
                  lines.add(BuyLine(id, '${x['name']}', q, co));
                });
                qty.text = '1';
                cost.clear();
              },
              child: const Text('Add item'),
            ),
            ...lines.map(
              (x) => ListTile(
                title: Text(x.name),
                subtitle: Text('${x.qty} × ${x.cost}'),
              ),
            ),
            field(note, 'Note'),
          ],
          FilledButton(
            onPressed: save,
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

Widget field(
  TextEditingController c,
  String label, {
  bool num = false,
  ValueChanged<String>? changed,
}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        onChanged: changed,
        keyboardType: num
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
      ),
    );
