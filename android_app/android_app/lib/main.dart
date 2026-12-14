
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'package:intl/intl.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ShopDB.instance.database;
  runApp(const KamalApp());
}

class ShopDB {
  ShopDB._();
  static final ShopDB instance = ShopDB._();
  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    _db = await openDatabase(
      p.join(dbPath, 'kamal_hardware.db'),
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE items(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            unit TEXT NOT NULL,
            price REAL NOT NULL,
            stock REAL NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE bills(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            bill_no TEXT NOT NULL,
            customer TEXT,
            date TEXT NOT NULL,
            total REAL NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE bill_items(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            bill_id INTEGER NOT NULL,
            item_name TEXT NOT NULL,
            qty REAL NOT NULL,
            unit TEXT NOT NULL,
            price REAL NOT NULL,
            total REAL NOT NULL
          )
        ''');
      },
    );
    return _db!;
  }

  Future<List<Map<String, dynamic>>> items() async {
    final db = await database;
    return db.query('items', orderBy: 'name COLLATE NOCASE');
  }

  Future<void> saveItem({
    int? id,
    required String name,
    required String unit,
    required double price,
    required double stock,
  }) async {
    final db = await database;
    final data = {
      'name': name,
      'unit': unit,
      'price': price,
      'stock': stock,
    };
    if (id == null) {
      await db.insert('items', data);
    } else {
      await db.update('items', data, where: 'id=?', whereArgs: [id]);
    }
  }

  Future<void> deleteItem(int id) async {
    final db = await database;
    await db.delete('items', where: 'id=?', whereArgs: [id]);
  }

  Future<void> addStock(int id, double qty) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE items SET stock = stock + ? WHERE id = ?',
      [qty, id],
    );
  }

  Future<List<Map<String, dynamic>>> bills() async {
    final db = await database;
    return db.query('bills', orderBy: 'id DESC');
  }

  Future<List<Map<String, dynamic>>> billDetails(int id) async {
    final db = await database;
    return db.query('bill_items', where: 'bill_id=?', whereArgs: [id]);
  }

  Future<void> createBill({
    required String customer,
    required List<CartLine> cart,
  }) async {
    final db = await database;
    final now = DateTime.now();
    final billNo = DateFormat('yyyyMMdd-HHmmss').format(now);
    final total = cart.fold<double>(0, (sum, line) => sum + line.total);

    await db.transaction((txn) async {
      for (final line in cart) {
        final rows = await txn.query(
          'items',
          columns: ['stock'],
          where: 'id=?',
          whereArgs: [line.id],
        );
        if (rows.isEmpty ||
            (rows.first['stock'] as num).toDouble() < line.qty) {
          throw Exception('اسٹاک کافی نہیں: ${line.name}');
        }
      }

      final billId = await txn.insert('bills', {
        'bill_no': billNo,
        'customer': customer,
        'date': now.toIso8601String(),
        'total': total,
      });

      for (final line in cart) {
        await txn.insert('bill_items', {
          'bill_id': billId,
          'item_name': line.name,
          'qty': line.qty,
          'unit': line.unit,
          'price': line.price,
          'total': line.total,
        });
        await txn.rawUpdate(
          'UPDATE items SET stock = stock - ? WHERE id = ?',
          [line.qty, line.id],
        );
      }
    });
  }
}

class CartLine {
  final int id;
  final String name;
  final String unit;
  final double qty;
  final double price;

  CartLine({
    required this.id,
    required this.name,
    required this.unit,
    required this.qty,
    required this.price,
  });

  double get total => qty * price;
}

class KamalApp extends StatelessWidget {
  const KamalApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: "Kamal Hardware Store",
      theme: ThemeData(
        colorSchemeSeed: Colors.blue,
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int page = 0;

  @override
  Widget build(BuildContext context) {
    final screens = [
      InventoryPage(key: ValueKey('inventory-$page')),
      BillingPage(key: ValueKey('billing-$page')),
      HistoryPage(key: ValueKey('history-$page')),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text("Kamal Khan & Brother's Hardware Store"),
        centerTitle: true,
      ),
      body: screens[page],
      bottomNavigationBar: NavigationBar(
        selectedIndex: page,
        onDestinationSelected: (value) => setState(() => page = value),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.inventory_2),
            label: 'Stock',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long),
            label: 'New Bill',
          ),
          NavigationDestination(
            icon: Icon(Icons.history),
            label: 'Bill History',
          ),
        ],
      ),
    );
  }
}

class InventoryPage extends StatefulWidget {
  const InventoryPage({super.key});

  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  List<Map<String, dynamic>> data = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final result = await ShopDB.instance.items();
    if (mounted) setState(() => data = result);
  }

  Future<void> itemDialog({Map<String, dynamic>? item}) async {
    final name = TextEditingController(text: item?['name'] ?? '');
    final price = TextEditingController(
      text: item == null ? '' : item['price'].toString(),
    );
    final stock = TextEditingController(
      text: item == null ? '0' : item['stock'].toString(),
    );
    String unit = item?['unit'] ?? 'PCS';
    const units = ['KG', 'PCS', 'Dozen', 'Meter', 'Foot'];

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: Text(item == null ? 'Add New Item' : 'Edit Item'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Item Name'),
                ),
                TextField(
                  controller: price,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Price (PKR)'),
                ),
                TextField(
                  controller: stock,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Stock'),
                ),
                DropdownButtonFormField<String>(
                  value: unit,
                  decoration: const InputDecoration(labelText: 'Unit'),
                  items: units.map((u) => DropdownMenuItem(
                    value: u,
                    child: Text(u),
                  )).toList(),
                  onChanged: (v) {
                    if (v != null) setDialog(() => unit = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final n = name.text.trim();
                final pr = double.tryParse(price.text);
                final st = double.tryParse(stock.text);
                if (n.isEmpty || pr == null || st == null ||
                    pr < 0 || st < 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('درست معلومات درج کریں')),
                  );
                  return;
                }
                await ShopDB.instance.saveItem(
                  id: item?['id'] as int?,
                  name: n,
                  unit: unit,
                  price: pr,
                  stock: st,
                );
                if (ctx.mounted) Navigator.pop(ctx);
                await load();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> stockDialog(Map<String, dynamic> item) async {
    final qty = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add Stock: ${item['name']}'),
        content: TextField(
          controller: qty,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Quantity to add'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final value = double.tryParse(qty.text);
              if (value == null || value <= 0) return;
              await ShopDB.instance.addStock(item['id'] as int, value);
              if (ctx.mounted) Navigator.pop(ctx);
              await load();
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => itemDialog(),
        icon: const Icon(Icons.add),
        label: const Text('Add Item'),
      ),
      body: data.isEmpty
          ? const Center(child: Text('No items yet. Add your first item.'))
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 90),
              itemCount: data.length,
              itemBuilder: (context, i) {
                final item = data[i];
                return Card(
                  margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: ListTile(
                    title: Text(item['name'].toString()),
                    subtitle: Text(
                      'Price: ${item['price']} PKR   |   Stock: ${item['stock']} ${item['unit']}',
                    ),
                    trailing: PopupMenuButton<String>(
                      onSelected: (value) async {
                        if (value == 'edit') {
                          await itemDialog(item: item);
                        } else if (value == 'stock') {
                          await stockDialog(item);
                        } else if (value == 'delete') {
                          final yes = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Delete Item?'),
                              content: Text('Delete ${item['name']}?'),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancel'),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Delete'),
                                ),
                              ],
                            ),
                          );
                          if (yes == true) {
                            await ShopDB.instance.deleteItem(item['id'] as int);
                            await load();
                          }
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(value: 'edit', child: Text('Edit Item')),
                        PopupMenuItem(value: 'stock', child: Text('Add Stock')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class BillingPage extends StatefulWidget {
  const BillingPage({super.key});

  @override
  State<BillingPage> createState() => _BillingPageState();
}

class _BillingPageState extends State<BillingPage> {
  List<Map<String, dynamic>> items = [];
  final List<CartLine> cart = [];
  final customer = TextEditingController();
  int? selectedId;
  final qty = TextEditingController(text: '1');

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final result = await ShopDB.instance.items();
    if (!mounted) return;
    setState(() {
      items = result;
      if (selectedId != null &&
          !items.any((e) => e['id'] == selectedId)) {
        selectedId = null;
      }
    });
  }

  double get total => cart.fold(0, (sum, line) => sum + line.total);

  void addToCart() {
    final id = selectedId;
    final amount = double.tryParse(qty.text);
    if (id == null || amount == null || amount <= 0) return;

    final item = items.firstWhere((e) => e['id'] == id);
    final already = cart
        .where((line) => line.id == id)
        .fold<double>(0, (sum, line) => sum + line.qty);

    final available = (item['stock'] as num).toDouble();
    if (already + amount > available) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Not enough stock')),
      );
      return;
    }

    setState(() {
      cart.add(CartLine(
        id: id,
        name: item['name'].toString(),
        unit: item['unit'].toString(),
        qty: amount,
        price: (item['price'] as num).toDouble(),
      ));
      qty.text = '1';
    });
  }

  Future<void> finishBill() async {
    if (cart.isEmpty) return;
    try {
      await ShopDB.instance.createBill(
        customer: customer.text.trim(),
        cart: cart,
      );
      if (!mounted) return;
      setState(() {
        cart.clear();
        customer.clear();
        selectedId = null;
      });
      await load();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bill saved successfully')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        TextField(
          controller: customer,
          decoration: const InputDecoration(
            labelText: 'Customer Name / Phone (optional)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        if (items.isEmpty)
          const Text('Add items in Stock before making a bill.')
        else
          DropdownButtonFormField<int>(
            value: selectedId,
            decoration: const InputDecoration(
              labelText: 'Select Item',
              border: OutlineInputBorder(),
            ),
            items: items.map((item) => DropdownMenuItem<int>(
              value: item['id'] as int,
              child: Text(
                '${item['name']}  (${item['stock']} ${item['unit']})',
              ),
            )).toList(),
            onChanged: (value) => setState(() => selectedId = value),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: qty,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Quantity',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 10),
            ElevatedButton.icon(
              onPressed: addToCart,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const Divider(height: 28),
        const Text(
          'Bill Items',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
        ),
        if (cart.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No items added to this bill.'),
          ),
        ...cart.asMap().entries.map((entry) {
          final index = entry.key;
          final line = entry.value;
          return Card(
            child: ListTile(
              title: Text(line.name),
              subtitle: Text(
                '${line.qty} ${line.unit} × ${line.price} = ${line.total.toStringAsFixed(2)} PKR',
              ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => setState(() => cart.removeAt(index)),
              ),
            ),
          );
        }),
        const SizedBox(height: 12),
        Text(
          'Grand Total: ${total.toStringAsFixed(2)} PKR',
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 48,
          child: ElevatedButton.icon(
            onPressed: cart.isEmpty ? null : finishBill,
            icon: const Icon(Icons.save),
            label: const Text('Save Bill'),
          ),
        ),
      ],
    );
  }
}

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  List<Map<String, dynamic>> data = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final result = await ShopDB.instance.bills();
    if (mounted) setState(() => data = result);
  }

  Future<void> showBill(Map<String, dynamic> bill) async {
    final details = await ShopDB.instance.billDetails(bill['id'] as int);
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Bill ${bill['bill_no']}'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Customer: ${bill['customer'] ?? ''}'),
              Text('Date: ${bill['date']}'),
              const Divider(),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: details.map((line) => ListTile(
                    dense: true,
                    title: Text(line['item_name'].toString()),
                    subtitle: Text(
                      '${line['qty']} ${line['unit']} × ${line['price']}',
                    ),
                    trailing: Text(
                      (line['total'] as num).toStringAsFixed(2),
                    ),
                  )).toList(),
                ),
              ),
              const Divider(),
              Text(
                'Total: ${bill['total']} PKR',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return data.isEmpty
        ? const Center(child: Text('No bills yet.'))
        : ListView.builder(
            itemCount: data.length,
            itemBuilder: (context, i) {
              final bill = data[i];
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                child: ListTile(
                  leading: const Icon(Icons.receipt),
                  title: Text('Bill ${bill['bill_no']}'),
                  subtitle: Text(
                    '${bill['customer'] ?? 'Customer'}\n${bill['date']}',
                  ),
                  isThreeLine: true,
                  trailing: Text(
                    '${(bill['total'] as num).toStringAsFixed(2)} PKR',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onTap: () => showBill(bill),
                ),
              );
            },
          );
  }
}
