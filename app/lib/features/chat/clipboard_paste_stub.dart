import 'clipboard_paste.dart';

Future<List<PastedAttachment>> readClipboardAttachments() async => const [];

void Function() listenWebPaste(
  void Function(List<PastedAttachment> attachments) onPaste,
) {
  return () {};
}
