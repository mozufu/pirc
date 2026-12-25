import 'package:pirc_client/pirc_client.dart';

/// Keeps every report a client makes.
class RecordingObserver implements ClientObserver {
  final requests = <RequestReport>[];
  final commands = <CommandReport>[];
  final streams = <StreamReport>[];

  @override
  void request(RequestReport report) => requests.add(report);

  @override
  void command(CommandReport report) => commands.add(report);

  @override
  void stream(StreamReport report) => streams.add(report);
}
