class HtmlHeadResponse {
  const HtmlHeadResponse({required this.finalUri, required this.html});

  final Uri finalUri;
  final String html;
}

/// Web builds rely on the Matrix homeserver's preview API because browsers
/// enforce CORS against arbitrary third-party HTML pages.
Future<HtmlHeadResponse?> fetchHtmlHeadDirect(Uri url) async => null;
