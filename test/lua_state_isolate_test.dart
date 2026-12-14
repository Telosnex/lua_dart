@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:lua_dart/lua_dart.dart';
import 'package:test/test.dart';

import 'lua_state_test.dart' show eval, sandboxed;

/// Interrupts while the spawning isolate runs Lua on its own thread.
Future<void> _interruptLater(
  (SharedLuaInterruptHandle, SendPort) message,
) async {
  final (shared, port) = message;
  final handle = LuaInterruptHandle.receive(shared);
  await Future<void>.delayed(const Duration(milliseconds: 200));
  handle.trigger();
  port.send(true);
}

/// Triggers each handle that [_runInterrupted] sends, after 0-2 ms.
Future<void> _triggerEach((SendPort, int) message) async {
  final (ready, seed) = message;
  final random = Random(seed);
  final handles = ReceivePort();
  ready.send(handles.sendPort);
  await for (final message in handles) {
    if (message == null) break;
    final handle = LuaInterruptHandle.receive(
      SharedLuaInterruptHandle.fromAddress(message as int),
    );
    await Future<void>.delayed(Duration(microseconds: random.nextInt(2000)));
    handle.trigger();
  }
  handles.close();
}

/// Runs `while true do end` [_kRuns] times; another isolate interrupts each
/// run. Sends `[worker, runs that stopped]` after each run; a run whose
/// interrupt is lost never stops.
Future<void> _runInterrupted((SendPort, int) message) async {
  final (progress, worker) = message;
  await LuaState.loadRuntime();
  final ready = ReceivePort();
  await Isolate.spawn(_triggerEach, (ready.sendPort, worker));
  final trigger = await ready.first as SendPort;
  for (var i = 1; i <= _kRuns; i++) {
    final ls = LuaState.newState();
    final handle = LuaInterruptHandle();
    ls.attachInterruptHandle(handle);
    ls.loadString('while true do end');
    trigger.send(handle.share().address);
    final status = ls.pCall(0, 0, 0);
    ls.close();
    if (status != ThreadStatus.luaErrInterrupt) throw StateError('$status');
    progress.send([worker, i]);
  }
  trigger.send(null);
}

const _kRuns = 400;

void main() {
  setUpAll(LuaState.loadRuntime);
  late LuaState ls;
  setUp(() => ls = sandboxed());
  tearDown(() => ls.close());

  for (final (name, code) in [
    ('a plain loop', 'while true do end'),
    (
      'a loop in pcall',
      'while true do pcall(function() while true do end end) end',
    ),
    (
      'a loop in an xpcall handler',
      'xpcall(error, function() while true do end end)',
    ),
    ('a coroutine', 'coroutine.wrap(function() while true do end end)()'),
    (
      'nested coroutines',
      '''
      coroutine.wrap(function()
        coroutine.resume(coroutine.create(function() while true do end end))
      end)()''',
    ),
    (
      'coroutines that yield',
      '''
      local co = coroutine.wrap(function()
        while true do coroutine.yield() end
      end)
      while true do co() end''',
    ),
    ('a host function that calls back into Lua', 'spin()'),
  ]) {
    test('interrupt from another isolate stops $name', () async {
      ls.register('spin', (ls) {
        ls.loadString('while true do end');
        ls.call(0, 0);
        return 0;
      });
      final ready = ReceivePort();
      final handle = LuaInterruptHandle();
      ls.attachInterruptHandle(handle);
      await Isolate.spawn(_interruptLater, (handle.share(), ready.sendPort));
      final stopwatch = Stopwatch()..start();
      ls.loadString(code);
      expect(ls.pCall(0, 0, 0), ThreadStatus.luaErrInterrupt);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(await ready.first, isTrue);
      ls.setTop(0);
      ls.detachInterruptHandle();
      ls.clearInterrupt();
      expect(eval(ls, 'return coroutine.wrap(function() return 7 end)()'), '7');
    });
  }

  // Twice as many Lua threads as CPUs: before the interrupt watch of
  // src/lua_dart.c, about 1 interrupt in some thousands was lost under load
  // (native_test/interrupt_stress.c has the same test in C).
  test('no interrupt is lost while every CPU is busy', () async {
    final workers = Platform.numberOfProcessors * 2;
    final progress = ReceivePort();
    final stopped = List.filled(workers, 0);
    final all = Completer<void>();
    progress.listen((message) {
      switch (message) {
        case [final int worker, final int runs]:
          stopped[worker] = runs;
          if (stopped.every((runs) => runs == _kRuns)) all.complete();
        case [final String? error, final String? stack]:
          // An uncaught error of a worker (onError).
          all.completeError(StateError('$error\n$stack'));
      }
    });
    for (var i = 0; i < workers; i++) {
      await Isolate.spawn(_runInterrupted, (
        progress.sendPort,
        i,
      ), onError: progress.sendPort);
    }
    await all.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () {
        // A run whose interrupt was lost never stops, and the VM cannot
        // exit while it runs: report, then exit.
        stderr.writeln(
          'FAILED: lost interrupts: '
          '${stopped.where((runs) => runs < _kRuns).length} of $workers '
          'threads did not finish their $_kRuns runs: $stopped',
        );
        exit(1);
      },
    );
    progress.close();
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a handle triggered after its state closed is safe', () async {
    final handle = LuaInterruptHandle();
    final other = sandboxed()..attachInterruptHandle(handle);
    other.close();
    final ready = ReceivePort();
    await Isolate.spawn(_interruptLater, (handle.share(), ready.sendPort));
    expect(await ready.first, isTrue);
    expect(handle.triggered, isTrue);
  });

  test('a handle crosses a channel of plain values as an int', () async {
    final handle = LuaInterruptHandle();
    final ready = ReceivePort();
    await Isolate.spawn(_triggerAddress, (
      handle.share().address,
      ready.sendPort,
    ));
    expect(await ready.first, isTrue);
    expect(handle.triggered, isTrue);
  });
}

void _triggerAddress((int, SendPort) message) {
  final (address, port) = message;
  LuaInterruptHandle.receive(
    SharedLuaInterruptHandle.fromAddress(address),
  ).trigger();
  port.send(true);
}
