import 'dart:isolate';

/// Oltre questa misura un testo si elabora fuori dal thread dell'interfaccia:
/// sotto, avviare un isolate costa più del lavoro.
const kOffThreadBytes = 256 * 1024;

/// Esegue [work] in un isolate se [size] lo giustifica. [work] deve catturare
/// solo dati semplici.
Future<T> offThread<T>(int size, T Function() work) async =>
    size < kOffThreadBytes ? work() : Isolate.run(work);
