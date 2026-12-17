import 'generated/bark.dart';

/// A [BarkLogger] that forwards records to [print].
///
/// Useful as a default during development. For production, implement
/// [BarkLogger] yourself to forward to `package:logging`, Sentry, etc.
class BarkPrintLogger extends BarkLogger {
  @override
  void log(LogLevel level, String target, String message) {
    print('[bark][${level.name}][$target] $message');
  }
}

/// Install a default [BarkPrintLogger].
///
/// Calling this again replaces the current logger and level; the replaced
/// logger is never released. [clearLogger] turns logging off. Throws the
/// [ErrorException] returned by [setLogger] if another logger for Rust's
/// `log` crate was installed in this process first.
BarkLogger barkAttachPrintLogger({LogLevel maxLevel = LogLevel.info}) {
  final logger = BarkPrintLogger();
  setLogger(logger: logger, maxLevel: maxLevel);
  return logger;
}
