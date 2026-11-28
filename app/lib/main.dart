import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

late SharedPreferences prefs;
const palette = [Color(0xFFB5838D), Colors.indigo, Colors.teal, Colors.deepOrange, Colors.green];
final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);
final seedIdx = ValueNotifier<int>(0);
final loggedIn = ValueNotifier<bool>(false);

int tzOff() => DateTime.now().timeZoneOffset.inMinutes;
String hms(int s) {
  String t(int v) => v.toString().padLeft(2, '0');
  return '${t(s ~/ 3600)}:${t((s % 3600) ~/ 60)}:${t(s % 60)}';
}
String hm(num s) {
  final m = (s / 60).round();
  return m >= 60 ? '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m' : '${m}m';
}
void toast(BuildContext c, String m) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

class ApiError implements Exception {
  final int code; final String msg; final dynamic body;
  ApiError(this.code, this.msg, this.body);
  @override String toString() => msg;
}

class Api {
  static String get base => prefs.getString('server') ?? 'http://10.0.2.2:8080';
  static String? get token => prefs.getString('token');
  static Map<String, String> get _h => {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'};
  static dynamic _d(http.Response r) {
    dynamic b;
    try { b = r.body.isEmpty ? null : jsonDecode(r.body); } catch (_) {}
    if (r.statusCode >= 400) {
      throw ApiError(r.statusCode, (b is Map && b['error'] != null) ? b['error'].toString() : 'Error ${r.statusCode}', b);
    }
    return b;
  }
  static const _to = Duration(seconds: 10);
  static Future<dynamic> get(String p) async => _d(await http.get(Uri.parse('$base$p'), headers: _h).timeout(_to));
  static Future<dynamic> post(String p, Map body) async => _d(await http.post(Uri.parse('$base$p'), headers: _h, body: jsonEncode(body)).timeout(_to));
  static Future<dynamic> put(String p, Map body) async => _d(await http.put(Uri.parse('$base$p'), headers: _h, body: jsonEncode(body)).timeout(_to));
  static Future<dynamic> delete(String p) async => _d(await http.delete(Uri.parse('$base$p'), headers: _h).timeout(_to));
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  prefs = await SharedPreferences.getInstance();
  themeMode.value = ThemeMode.values[prefs.getInt('theme') ?? 0];
  seedIdx.value = prefs.getInt('seed') ?? 0;
  loggedIn.value = Api.token != null;
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  ThemeData _t(Brightness b) {
    final cs = ColorScheme.fromSeed(seedColor: palette[seedIdx.value], brightness: b);
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      scaffoldBackgroundColor: Colors.transparent,
      appBarTheme: AppBarTheme(backgroundColor: Colors.transparent, elevation: 0, scrolledUnderElevation: 0, titleTextStyle: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: cs.onSurface)),
      cardTheme: CardThemeData(elevation: 0, color: cs.surfaceContainerHigh.withOpacity(0.72), margin: const EdgeInsets.symmetric(vertical: 6), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
      inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: cs.surfaceContainerHigh.withOpacity(0.72), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none)),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(120, 52), shape: const StadiumBorder(), textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(120, 52), shape: const StadiumBorder())),
      navigationBarTheme: NavigationBarThemeData(height: 70, backgroundColor: cs.surface.withOpacity(0.75), indicatorColor: cs.primaryContainer),
    );
  }
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([themeMode, seedIdx, loggedIn]),
        builder: (c, _) => MaterialApp(
          title: 'FocusNest',
          debugShowCheckedModeBanner: false,
          themeMode: themeMode.value,
          theme: _t(Brightness.light),
          darkTheme: _t(Brightness.dark),
          builder: (c, child) => AppBg(child: child!),
          home: loggedIn.value ? const Shell() : const AuthPage(),
        ),
      );
}

class Loader extends StatefulWidget {
  final Future<dynamic> Function() load;
  final Widget Function(BuildContext, dynamic, VoidCallback) build;
  const Loader({super.key, required this.load, required this.build});
  @override State<Loader> createState() => _LoaderState();
}
class _LoaderState extends State<Loader> {
  late Future<dynamic> f;
  @override void initState() { super.initState(); f = widget.load(); }
  void reload() => setState(() { f = widget.load(); });
  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: f,
        builder: (c, s) {
          if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (s.hasError) {
            return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(padding: const EdgeInsets.all(16), child: Text('${s.error}', textAlign: TextAlign.center)),
              FilledButton(onPressed: reload, child: const Text('Retry')),
            ]));
          }
          return widget.build(c, s.data, reload);
        },
      );
}

class Ring extends StatelessWidget {
  final double value, size; final bool onDark; final Widget child;
  const Ring({super.key, required this.value, required this.child, this.size = 250, this.onDark = false});
  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    return SizedBox(width: size, height: size, child: CustomPaint(
      painter: _RingPainter(value, onDark ? Colors.white : cs.primary, onDark ? Colors.white : cs.tertiary, onDark ? Colors.white24 : cs.surfaceContainerHighest, onDark),
      child: Center(child: child)));
  }
}
class _RingPainter extends CustomPainter {
  final double v; final Color fg, fg2, bg; final bool disc;
  _RingPainter(this.v, this.fg, this.fg2, this.bg, this.disc);
  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width * 0.065;
    final rect = Rect.fromLTWH(w / 2, w / 2, s.width - w, s.height - w);
    if (disc) canvas.drawCircle(rect.center, rect.width / 2 - w, Paint()..shader = RadialGradient(colors: [Colors.white.withOpacity(0.22), Colors.white.withOpacity(0.04)]).createShader(rect));
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = w..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 6.2832, false, p..color = bg);
    if (v > 0) {
      if (fg != fg2) p.shader = SweepGradient(colors: [fg, fg2, fg], transform: const GradientRotation(-1.5708)).createShader(rect);
      else p.color = fg;
      canvas.drawArc(rect, -1.5708, 6.2832 * v, false, p);
    }
  }
  @override
  bool shouldRepaint(_RingPainter o) => o.v != v || o.fg != fg || o.fg2 != fg2 || o.bg != bg;
}
class _BgRings extends CustomPainter {
  final Color c;
  _BgRings(this.c);
  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = c;
    for (var i = 1; i <= 5; i++) { canvas.drawCircle(Offset(s.width * 0.95, s.height * 0.08), 60.0 * i, p); }
    for (var i = 1; i <= 4; i++) { canvas.drawCircle(Offset(s.width * 0.02, s.height * 0.88), 55.0 * i, p); }
  }
  @override
  bool shouldRepaint(_BgRings o) => o.c != c;
}
class AppBg extends StatelessWidget {
  final Widget child;
  const AppBg({super.key, required this.child});
  Widget blob(Color c, double size) => Container(width: size, height: size, decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [c, c.withOpacity(0)])));
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(fit: StackFit.expand, children: [
      DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [
        Color.alphaBlend(cs.primary.withOpacity(0.14), cs.surface), cs.surface, Color.alphaBlend(cs.tertiary.withOpacity(0.12), cs.surface)]))),
      Positioned(top: -100, right: -80, child: blob(cs.primary.withOpacity(dark ? 0.35 : 0.40), 340)),
      Positioned(top: 330, left: -140, child: blob(cs.tertiary.withOpacity(dark ? 0.25 : 0.32), 320)),
      Positioned(bottom: -120, right: -70, child: blob(cs.secondary.withOpacity(dark ? 0.28 : 0.35), 320)),
      Positioned.fill(child: CustomPaint(painter: _BgRings(cs.primary.withOpacity(dark ? 0.14 : 0.18)))),
      child,
    ]);
  }
}
Widget kv(String k, String v) => Column(children: [
      Text(k, style: const TextStyle(color: Colors.white70)),
      Text(v, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Colors.white)),
    ]);
Widget statTile(BuildContext c, IconData i, String big, String small) => Expanded(
    child: Card(margin: const EdgeInsets.all(4), child: Padding(padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6), child: Column(children: [
      Icon(i, color: Theme.of(c).colorScheme.primary), const SizedBox(height: 4),
      Text(big, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)), Text(small, style: const TextStyle(fontSize: 12)),
    ]))));

// ------------------------------------------------------------ AUTH
class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override State<AuthPage> createState() => _AuthState();
}
class _AuthState extends State<AuthPage> {
  final server = TextEditingController(text: Api.base);
  final login = TextEditingController(), pass = TextEditingController(), user = TextEditingController();
  final first = TextEditingController(), last = TextEditingController(), country = TextEditingController();
  bool reg = false, busy = false;

  Future<void> submit() async {
    setState(() => busy = true);
    try {
      await prefs.setString('server', server.text.trim().replaceAll(RegExp(r'/+$'), ''));
      final r = reg
          ? await Api.post('/api/auth/register', {'username': user.text, 'email': login.text, 'password': pass.text, 'firstName': first.text, 'lastName': last.text, 'country': country.text})
          : await Api.post('/api/auth/login', {'login': login.text, 'password': pass.text});
      await prefs.setString('token', r['token']);
      loggedIn.value = true;
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
    if (mounted) setState(() => busy = false);
  }

  Widget tf(TextEditingController c, String l, {bool obscure = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(controller: c, obscureText: obscure, decoration: InputDecoration(labelText: l)));

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(children: [
                  Container(width: 88, height: 88, decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [Theme.of(context).colorScheme.primary, Theme.of(context).colorScheme.tertiary])), child: const Icon(Icons.timer_rounded, size: 48, color: Colors.white)),
                  const SizedBox(height: 8),
                  const Text('FocusNest', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 24),
                  tf(server, 'Server URL (e.g. http://192.168.1.10:8080)'),
                  if (reg) ...[tf(user, 'Username'), tf(first, 'First name'), tf(last, 'Last name'), tf(country, 'Country')],
                  tf(login, reg ? 'Email' : 'Email or username'),
                  tf(pass, 'Password', obscure: true),
                  SizedBox(width: double.infinity, child: FilledButton(onPressed: busy ? null : submit, child: Text(busy ? '...' : (reg ? 'Create account' : 'Sign in')))),
                  TextButton(onPressed: () => setState(() => reg = !reg), child: Text(reg ? 'I already have an account' : 'Create an account')),
                ]),
              ),
            ),
          ),
        ),
      );
}

// ------------------------------------------------------------ SHELL
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override State<Shell> createState() => _ShellState();
}
class _ShellState extends State<Shell> {
  int i = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: IndexedStack(index: i, children: [
          i == 0 ? const HomeTab() : const SizedBox(),
          const TimerTab(),
          i == 2 ? const ChallengesTab() : const SizedBox(),
          i == 3 ? const StatsTab() : const SizedBox(),
          i == 4 ? const ProfileTab() : const SizedBox(),
        ]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: i,
          onDestinationSelected: (v) => setState(() => i = v),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
            NavigationDestination(icon: Icon(Icons.timer), label: 'Timer'),
            NavigationDestination(icon: Icon(Icons.emoji_events), label: 'Challenges'),
            NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Stats'),
            NavigationDestination(icon: Icon(Icons.person), label: 'Profile'),
          ],
        ),
      );
}

// ------------------------------------------------------------ HOME
class HomeTab extends StatelessWidget {
  const HomeTab({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('FocusNest')),
        body: Loader(
          load: () async => [await Api.get('/api/statistics/dashboard?tz=${tzOff()}'), await Api.get('/api/leaderboard/weekly')],
          build: (c, d, reload) {
            final s = d[0] as Map; final lb = d[1] as List;
            final goal = (s['goalSec'] as num).toInt(), today = (s['todaySec'] as num).toInt();
            return RefreshIndicator(
              onRefresh: () async => reload(),
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 26, 20, 22),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(36),
                    gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF6D6875), Color(0xFFB5838D), Color(0xFFE5989B)]),
                    boxShadow: [BoxShadow(color: const Color(0xFFB5838D).withOpacity(0.45), blurRadius: 32, offset: const Offset(0, 14))],
                  ),
                  child: Column(children: [
                    Ring(size: 210, onDark: true, value: (today / goal).clamp(0.0, 1.0), child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('${((today / goal) * 100).clamp(0, 100).round()}%', style: const TextStyle(fontSize: 46, fontWeight: FontWeight.w800, color: Colors.white)),
                      const Text('of daily goal', style: TextStyle(color: Colors.white70)),
                    ])),
                    const SizedBox(height: 18),
                    Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [kv('Today', hm(today)), kv('Goal', hm(goal))]),
                  ]),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  statTile(c, Icons.local_fire_department_rounded, '${s['streak']}', 'day streak'),
                  statTile(c, Icons.star_rounded, 'Lv ${s['level']}', '${s['xp']} XP'),
                  statTile(c, Icons.schedule_rounded, hm(s['weekSec']), 'this week'),
                ]),
                const SizedBox(height: 8),
                Text('Weekly leaderboard', style: Theme.of(c).textTheme.titleMedium),
                if (lb.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No sessions this week yet.')),
                for (final r in lb)
                  ListTile(
                    leading: CircleAvatar(child: Text('${r['rank']}')),
                    title: Text(r['username'], style: TextStyle(fontWeight: r['isMe'] == true ? FontWeight.bold : FontWeight.normal)),
                    trailing: Text(hm(r['sec'])),
                  ),
                const SizedBox(height: 8),
                Text('Badges', style: Theme.of(c).textTheme.titleMedium),
                Wrap(spacing: 8, children: [
                  for (final b in (s['badges'] as List)) Chip(avatar: const Icon(Icons.military_tech), label: Text(b['name'])),
                  if ((s['badges'] as List).isEmpty) const Text('Finish your first session to earn a badge!'),
                ]),
              ]),
            );
          },
        ),
      );
}

// ------------------------------------------------------------ TIMER
class TimerTab extends StatefulWidget {
  const TimerTab({super.key});
  @override State<TimerTab> createState() => _TimerState();
}
class _TimerState extends State<TimerTab> {
  static const modes = ['focus', 'pomodoro', 'stopwatch'];
  int mode = 0, brk = 0;
  final subject = TextEditingController(text: 'General'), target = TextEditingController(text: '25');
  Map? s;
  DateTime recv = DateTime.now();
  Timer? tick;
  bool alerted = false;

  @override
  void initState() {
    super.initState();
    restore();
    tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (brk > 0) {
        brk--;
        if (brk == 0) ring('Break over - ready for the next round!');
      } else {
        check();
      }
      setState(() {});
    });
  }
  @override void dispose() { tick?.cancel(); super.dispose(); }

  bool get running => s?['status'] == 'running';
  int get tgt => s == null ? 0 : (s!['targetSec'] as num).toInt();
  int get elapsed => s == null ? 0 : (s!['elapsedSec'] as num).toInt() + (running ? DateTime.now().difference(recv).inSeconds : 0);

  void setS(dynamic a) {
    s = a == null ? null : Map.from(a as Map);
    recv = DateTime.now();
    if (s != null) { mode = modes.indexOf(s!['mode']); if (mode < 0) mode = 0; }
  }
  Future<void> restore() async {
    try { final r = await Api.get('/api/sessions/active'); setS(r['active']); } catch (_) {}
    if (mounted) setState(() {});
  }
  void ring(String m) {
    SystemSound.play(SystemSoundType.alert);
    HapticFeedback.heavyImpact();
    if (mounted) showDialog(context: context, builder: (d) => AlertDialog(title: const Text('FocusNest'), content: Text(m), actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))]));
  }
  void check() {
    if (s != null && running && tgt > 0 && elapsed >= tgt && !alerted) {
      alerted = true;
      if (mode == 1) { stop(); } else { ring('Target reached! Keep going or stop when you want.'); }
    }
  }
  Future<void> call(Future<void> Function() f) async {
    try {
      await f();
    } on ApiError catch (e) {
      if (e.code == 409 && e.body is Map && e.body['active'] != null) { setS(e.body['active']); } else if (mounted) { toast(context, e.msg); }
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
    if (mounted) setState(() {});
  }
  Future<void> start() => call(() async {
        alerted = false; brk = 0;
        final m = int.tryParse(target.text) ?? 25;
        setS(await Api.post('/api/sessions/start', {'subject': subject.text, 'mode': modes[mode], 'targetSec': mode == 2 ? 0 : m * 60}));
      });
  Future<void> pause() => call(() async => setS(await Api.post('/api/sessions/pause', {})));
  Future<void> resume() => call(() async => setS(await Api.post('/api/sessions/resume', {})));
  Future<void> stop() => call(() async {
        final r = await Api.post('/api/sessions/stop', {'tz': tzOff()});
        final pomo = mode == 1;
        setS(null); alerted = false;
        final nb = r['newBadges'] as List;
        if (r['counted'] == true) {
          if (pomo) brk = 300;
          ring('Session saved: ${hm(r['durationSec'])}  +${r['xpGained']} XP${nb.isEmpty ? '' : '\nNew badges: ${nb.join(', ')}'}${pomo ? '\nTake a 5 min break.' : ''}');
        } else {
          ring('Session too short (under 30 s) - not counted.');
        }
      });

  @override
  Widget build(BuildContext context) {
    final active = s != null;
    final shown = brk > 0 ? brk : (active ? (tgt > 0 ? (tgt - elapsed).clamp(0, 999999) : elapsed) : (mode == 2 ? 0 : (int.tryParse(target.text) ?? 25) * 60));
    final prog = (active && tgt > 0) ? (elapsed / tgt).clamp(0.0, 1.0) : 0.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Study Timer')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        if (!active)
          SegmentedButton<int>(
            segments: const [ButtonSegment(value: 0, label: Text('Focus')), ButtonSegment(value: 1, label: Text('Pomodoro')), ButtonSegment(value: 2, label: Text('Stopwatch'))],
            selected: {mode},
            onSelectionChanged: (v) => setState(() { mode = v.first; target.text = mode == 1 ? '25' : '45'; }),
          ),
        const SizedBox(height: 16),
        TextField(controller: subject, enabled: !active, decoration: const InputDecoration(labelText: 'Subject')),
        if (mode != 2) ...[
          const SizedBox(height: 12),
          TextField(controller: target, enabled: !active, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: mode == 1 ? 'Work duration (min)' : 'Target (min)')),
        ],
        const SizedBox(height: 20),
        Center(child: Ring(
          value: brk > 0 ? brk / 300 : prog,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(brk > 0 ? 'BREAK' : (active ? (running ? 'FOCUSING' : 'PAUSED') : 'READY'), style: TextStyle(letterSpacing: 2, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
            Text(hms(shown), style: const TextStyle(fontSize: 46, fontWeight: FontWeight.w300, fontFeatures: [FontFeature.tabularFigures()])),
            if (active) Text(subject.text),
          ]),
        )),
        const SizedBox(height: 24),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (!active) FilledButton.icon(onPressed: start, icon: const Icon(Icons.play_arrow), label: const Text('Start')),
          if (active && running) FilledButton.tonalIcon(onPressed: pause, icon: const Icon(Icons.pause), label: const Text('Pause')),
          if (active && !running) FilledButton.icon(onPressed: resume, icon: const Icon(Icons.play_arrow), label: const Text('Resume')),
          if (active) ...[const SizedBox(width: 12), OutlinedButton.icon(onPressed: stop, icon: const Icon(Icons.stop), label: const Text('Stop'))],
        ]),
        const SizedBox(height: 16),
        const Center(child: Text('Time is computed by the server from timestamps: it keeps running if you close the app.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12))),
      ]),
    );
  }
}

// ------------------------------------------------------------ CHALLENGES
const chTypes = {'timegoal': 'Time Goal', 'speedrace': 'Speed Race', 'ranking': 'Ranking Battle', 'streak': 'Streak Challenge'};

class ChallengesTab extends StatelessWidget {
  const ChallengesTab({super.key});

  Future<void> create(BuildContext c, VoidCallback reload) async {
    final name = TextEditingController(), tgt = TextEditingController(text: '600'), days = TextEditingController(text: '7');
    var type = 'timegoal';
    final ok = await showDialog<bool>(
      context: c,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('New challenge'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
            DropdownButton<String>(value: type, isExpanded: true, items: [for (final e in chTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))], onChanged: (v) => set(() => type = v!)),
            TextField(controller: tgt, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: type == 'streak' ? 'Daily minimum (minutes)' : 'Target (minutes)')),
            TextField(controller: days, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Duration (days)')),
          ])),
          actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Create'))],
        ),
      ),
    );
    if (ok != true) return;
    try {
      final r = await Api.post('/api/challenges', {'name': name.text, 'type': type, 'targetMinutes': int.tryParse(tgt.text) ?? 60, 'days': int.tryParse(days.text) ?? 7});
      reload();
      if (c.mounted) toast(c, 'Created! Share code ${r['code']}');
    } catch (e) {
      if (c.mounted) toast(c, '$e');
    }
  }

  Future<void> joinCode(BuildContext c, VoidCallback reload) async {
    final code = TextEditingController();
    final ok = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        title: const Text('Join with a code'),
        content: TextField(controller: code, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Code')),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Join'))],
      ),
    );
    if (ok != true) return;
    try { await Api.post('/api/challenges/join-code', {'code': code.text}); reload(); } catch (e) { if (c.mounted) toast(c, '$e'); }
  }

  @override
  Widget build(BuildContext context) => Loader(
        load: () => Api.get('/api/challenges'),
        build: (c, d, reload) {
          final l = d as List;
          return Scaffold(
            appBar: AppBar(title: const Text('Challenges'), actions: [IconButton(icon: const Icon(Icons.vpn_key), tooltip: 'Join with code', onPressed: () => joinCode(c, reload))]),
            floatingActionButton: FloatingActionButton(onPressed: () => create(c, reload), child: const Icon(Icons.add)),
            body: RefreshIndicator(
              onRefresh: () async => reload(),
              child: l.isEmpty
                  ? ListView(children: const [Padding(padding: EdgeInsets.all(32), child: Text('No challenges yet. Create one with +'))])
                  : ListView(children: [
                      for (final x in l)
                        Card(
                          child: ListTile(
                            leading: Icon(x['ended'] == true ? Icons.flag : Icons.emoji_events),
                            title: Text(x['name']),
                            subtitle: Text('${chTypes[x['type']] ?? x['type']} · ${x['targetMinutes']} min · ${x['participants']} participant(s)${x['code'] != null ? '\nCode: ${x['code']}' : ''}'),
                            isThreeLine: x['code'] != null,
                            trailing: x['joined'] == true
                                ? const Icon(Icons.chevron_right)
                                : FilledButton(
                                    onPressed: x['ended'] == true ? null : () async {
                                      try { await Api.post('/api/challenges/${x['id']}/join', {}); reload(); } catch (e) { if (c.mounted) toast(c, '$e'); }
                                    },
                                    child: const Text('Join')),
                            onTap: x['joined'] == true ? () => Navigator.push(c, MaterialPageRoute(builder: (_) => RankingPage(id: x['id']))).then((_) => reload()) : null,
                          ),
                        ),
                    ]),
            ),
          );
        },
      );
}

class RankingPage extends StatefulWidget {
  final String id;
  const RankingPage({super.key, required this.id});
  @override State<RankingPage> createState() => _RankingState();
}
class _RankingState extends State<RankingPage> {
  Map? data; String? err; Timer? t;
  @override
  void initState() {
    super.initState();
    load();
    t = Timer.periodic(const Duration(seconds: 10), (_) => load());   // live-ish refresh
  }
  @override void dispose() { t?.cancel(); super.dispose(); }
  Future<void> load() async {
    try { final r = await Api.get('/api/challenges/${widget.id}/ranking'); if (mounted) setState(() { data = r; err = null; }); }
    catch (e) { if (mounted) setState(() => err = '$e'); }
  }
  @override
  Widget build(BuildContext context) {
    final rows = (data?['rows'] as List?) ?? [];
    return AppBg(child: Scaffold(
      appBar: AppBar(title: Text(data?['name'] ?? 'Ranking')),
      body: err != null
          ? Center(child: Text(err!))
          : data == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(children: [
                  Padding(padding: const EdgeInsets.all(16), child: Text('${chTypes[data!['type']]} · target ${data!['targetMinutes']} min${data!['type'] == 'streak' ? '/day for ${data!['durationDays']} days' : ''}')),
                  for (final r in rows)
                    ListTile(
                      leading: CircleAvatar(child: Text('${r['rank']}')),
                      title: Text(r['username'], style: TextStyle(fontWeight: r['isMe'] == true ? FontWeight.bold : FontWeight.normal)),
                      subtitle: r['reached'] == true ? const Text('Goal reached!') : null,
                      trailing: Text('${r['value']} ${data!['unit']}'),
                    ),
                ]),
    ));
  }
}

// ------------------------------------------------------------ STATS
class StatsTab extends StatelessWidget {
  const StatsTab({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Statistics')),
        body: Loader(
          load: () async => [await Api.get('/api/statistics/dashboard?tz=${tzOff()}'), await Api.get('/api/sessions/history')],
          build: (c, d, reload) {
            final s = d[0] as Map; final hist = d[1] as List;
            final days = s['days'] as List;
            final week = days.sublist(days.length - 7);
            final maxW = week.fold<int>(1, (m, e) => (e['sec'] as num).toInt() > m ? (e['sec'] as num).toInt() : m);
            final primary = Theme.of(c).colorScheme.primary;
            final subjects = s['subjects'] as List;
            final maxS = subjects.fold<int>(1, (m, e) => (e['sec'] as num).toInt() > m ? (e['sec'] as num).toInt() : m);
            return RefreshIndicator(
              onRefresh: () async => reload(),
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  Chip(label: Text('Total ${hm(s['totalSec'])}')), Chip(label: Text('Today ${hm(s['todaySec'])}')),
                  Chip(label: Text('Week ${hm(s['weekSec'])}')), Chip(label: Text('Month ${hm(s['monthSec'])}')),
                  Chip(label: Text('${s['sessions']} sessions')), Chip(label: Text('Avg ${hm(s['avgSec'])}')),
                  Chip(label: Text('Streak ${s['streak']} d')),
                ]),
                const SizedBox(height: 16),
                Text('Last 7 days', style: Theme.of(c).textTheme.titleMedium),
                SizedBox(
                  height: 140,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    for (final e in week)
                      Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                        Text(hm(e['sec']), style: const TextStyle(fontSize: 10)),
                        Container(margin: const EdgeInsets.symmetric(horizontal: 4), height: 4 + 90.0 * (e['sec'] as num) / maxW, decoration: BoxDecoration(color: primary, borderRadius: BorderRadius.circular(4))),
                        Text((e['date'] as String).substring(8), style: const TextStyle(fontSize: 10)),
                      ])),
                  ]),
                ),
                const SizedBox(height: 16),
                Text('Activity (35 days)', style: Theme.of(c).textTheme.titleMedium),
                const SizedBox(height: 8),
                Wrap(spacing: 4, runSpacing: 4, children: [
                  for (final e in days)
                    Tooltip(
                      message: '${e['date']}: ${hm(e['sec'])}',
                      child: Container(width: 18, height: 18, decoration: BoxDecoration(
                          color: (e['sec'] as num) == 0 ? Theme.of(c).colorScheme.surfaceContainerHighest : primary.withOpacity((0.25 + (e['sec'] as num) / 7200).clamp(0.25, 1.0).toDouble()),
                          borderRadius: BorderRadius.circular(4))),
                    ),
                ]),
                const SizedBox(height: 16),
                Text('By subject', style: Theme.of(c).textTheme.titleMedium),
                for (final e in subjects)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [
                    SizedBox(width: 90, child: Text(e['subject'], overflow: TextOverflow.ellipsis)),
                    Expanded(child: LinearProgressIndicator(value: (e['sec'] as num) / maxS, minHeight: 10)),
                    const SizedBox(width: 8), Text(hm(e['sec'])),
                  ])),
                const SizedBox(height: 16),
                Text('History', style: Theme.of(c).textTheme.titleMedium),
                for (final h in hist)
                  ListTile(
                    dense: true,
                    leading: Icon(h['counted'] == true ? Icons.check_circle : Icons.cancel, color: h['counted'] == true ? Colors.green : Colors.grey),
                    title: Text('${h['subject']} · ${h['mode']}'),
                    subtitle: Text(DateTime.parse(h['startedAt']).toLocal().toString().substring(0, 16)),
                    trailing: Text(hm(h['durationSec'])),
                  ),
              ]),
            );
          },
        ),
      );
}

// ------------------------------------------------------------ PROFILE
class ProfileTab extends StatelessWidget {
  const ProfileTab({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Profile')),
        body: Loader(load: () => Api.get('/api/users/profile'), build: (c, d, reload) => ProfileForm(p: d as Map)),
      );
}
class ProfileForm extends StatefulWidget {
  final Map p;
  const ProfileForm({super.key, required this.p});
  @override State<ProfileForm> createState() => _ProfileFormState();
}
class _ProfileFormState extends State<ProfileForm> {
  late final first = TextEditingController(text: widget.p['firstName']);
  late final last = TextEditingController(text: widget.p['lastName']);
  late final country = TextEditingController(text: widget.p['country']);
  late bool pub = widget.p['isPublic'] == true;

  Future<void> save() async {
    try {
      await Api.put('/api/users/profile', {'firstName': first.text, 'lastName': last.text, 'country': country.text, 'isPublic': pub});
      if (mounted) toast(context, 'Saved');
    } catch (e) { if (mounted) toast(context, '$e'); }
  }
  Future<void> logout() async { await prefs.remove('token'); loggedIn.value = false; }
  Future<void> del() async {
    final ok = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
      title: const Text('Delete account?'), content: const Text('All your data will be erased permanently.'),
      actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete'))]));
    if (ok != true) return;
    try { await Api.delete('/api/users/profile'); await logout(); } catch (e) { if (mounted) toast(context, '$e'); }
  }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        ListTile(leading: const CircleAvatar(child: Icon(Icons.person)), title: Text('@${widget.p['username']}'), subtitle: Text('${widget.p['email']}\nLevel ${widget.p['level']} · ${widget.p['xp']} XP'), isThreeLine: true),
        const SizedBox(height: 8),
        TextField(controller: first, decoration: const InputDecoration(labelText: 'First name')),
        const SizedBox(height: 12),
        TextField(controller: last, decoration: const InputDecoration(labelText: 'Last name')),
        const SizedBox(height: 12),
        TextField(controller: country, decoration: const InputDecoration(labelText: 'Country')),
        SwitchListTile(title: const Text('Visible in public leaderboards'), value: pub, onChanged: (v) => setState(() => pub = v)),
        FilledButton(onPressed: save, child: const Text('Save')),
        const Divider(height: 32),
        const Text('Appearance'),
        const SizedBox(height: 8),
        SegmentedButton<ThemeMode>(
          segments: const [ButtonSegment(value: ThemeMode.system, label: Text('Auto')), ButtonSegment(value: ThemeMode.light, label: Text('Light')), ButtonSegment(value: ThemeMode.dark, label: Text('Dark'))],
          selected: {themeMode.value},
          onSelectionChanged: (v) { themeMode.value = v.first; prefs.setInt('theme', v.first.index); setState(() {}); },
        ),
        const SizedBox(height: 12),
        Row(children: [
          for (var i = 0; i < palette.length; i++)
            GestureDetector(
              onTap: () { seedIdx.value = i; prefs.setInt('seed', i); },
              child: Container(margin: const EdgeInsets.only(right: 10), width: 36, height: 36, decoration: BoxDecoration(color: palette[i], shape: BoxShape.circle, border: Border.all(width: 3, color: seedIdx.value == i ? Colors.white : Colors.transparent))),
            ),
        ]),
        const Divider(height: 32),
        OutlinedButton.icon(onPressed: logout, icon: const Icon(Icons.logout), label: const Text('Sign out')),
        TextButton(onPressed: del, child: const Text('Delete my account', style: TextStyle(color: Colors.red))),
      ]);
}
