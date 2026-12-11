import 'package:web/web.dart' as web;

void setBrowserTabTitleImpl(String title) {
  if (web.document.title != title) {
    web.document.title = title;
  }
}
