import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BasharDownloaderApp());
}

class BasharDownloaderApp extends StatelessWidget {
  const BasharDownloaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BASHAR',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF0284C7),
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0B1120),
      ),
      home: const HomeScreen(),
    );
  }
}

class SocialPlatform {
  final String id;
  final String name;
  final String hint;
  final Color color;
  final IconData icon;

  const SocialPlatform({
    required this.id,
    required this.name,
    required this.hint,
    required this.color,
    required this.icon,
  });
}

class StatusItem {
  final String uriOrPath;
  final String name;
  final bool isVideo;
  final bool isSaf;

  StatusItem({
    required this.uriOrPath,
    required this.name,
    required this.isVideo,
    required this.isSaf,
  });
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const MethodChannel _platformChannel = MethodChannel('com.bashar.downloader/native');
  final TextEditingController _urlController = TextEditingController();

  final List<SocialPlatform> _platforms = const [
    SocialPlatform(
      id: 'tiktok',
      name: 'تيك توك',
      hint: 'https://vm.tiktok.com/...',
      color: Color(0xFF00F2FE),
      icon: Icons.music_note_rounded,
    ),
    SocialPlatform(
      id: 'instagram',
      name: 'إنستغرام',
      hint: 'https://www.instagram.com/reel/...',
      color: Color(0xFFE1306C),
      icon: Icons.camera_alt_rounded,
    ),
    SocialPlatform(
      id: 'whatsapp',
      name: 'حالات واتساب',
      hint: '',
      color: Color(0xFF25D366),
      icon: Icons.chat_bubble_rounded,
    ),
  ];

  int _selectedPlatformIndex = 0;
  bool _isLoading = false;
  double _progress = 0.0;
  String _statusMessage = '';
  bool _isSuccess = false;

  List<StatusItem> _waStatuses = [];
  bool _loadingStatuses = false;
  bool _needsWaPermission = false;

  @override
  void initState() {
    super.initState();
    _initNativeShareHandler();
  }

  Future<void> _initNativeShareHandler() async {
    _platformChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText' && call.arguments is String) {
        _extractAndDetectPlatform(call.arguments as String, autoStart: true);
      }
    });

    try {
      final initialText = await _platformChannel.invokeMethod<String>('getInitialSharedText');
      if (initialText != null && initialText.isNotEmpty) {
        _extractAndDetectPlatform(initialText, autoStart: true);
      }
    } catch (_) {}
  }

  String _cleanUrl(String raw) {
    final regex = RegExp(r'(https?://[^\s"<>]+)');
    final match = regex.firstMatch(raw.trim());
    String url = match != null ? match.group(0)! : raw.trim();
    url = url.replaceAll(RegExp(r'[,;\)\]\}\]+$'), '');
    return url;
  }

  void _extractAndDetectPlatform(String text, {bool autoStart = false}) {
    final url = _cleanUrl(text);
    if (url.isEmpty) return;

    int detectedIndex = _selectedPlatformIndex;
    final lower = url.toLowerCase();
    if (lower.contains('tiktok.com')) {
      detectedIndex = 0;
    } else if (lower.contains('instagram.com') || lower.contains('instagr.am')) {
      detectedIndex = 1;
    }

    setState(() {
      _selectedPlatformIndex = detectedIndex;
      _urlController.text = url;
    });

    if (autoStart) {
      _startDownloadProcess();
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.isNotEmpty) {
      _extractAndDetectPlatform(data.text!, autoStart: false);
    }
  }

  Future<void> _requestPermissions() async {
    if (Platform.isAndroid) {
      await [
        Permission.videos,
        Permission.photos,
        Permission.storage,
      ].request();
    }
  }

  Future<void> _loadWhatsAppStatuses() async {
    if (!Platform.isAndroid) return;
    setState(() {
      _loadingStatuses = true;
      _needsWaPermission = false;
    });

    await _requestPermissions();

    try {
      final result = await _platformChannel.invokeMethod<Map>('getWhatsAppStatuses');
      if (result != null) {
        final bool hasPermission = result['hasPermission'] == true;
        final List items = result['items'] ?? [];
        final parsed = items.map((e) {
          final map = Map<String, dynamic>.from(e as Map);
          return StatusItem(
            uriOrPath: map['uri'] ?? '',
            name: map['name'] ?? 'status',
            isVideo: map['isVideo'] == true,
            isSaf: map['isSaf'] == true,
          );
        }).toList();

        setState(() {
          _needsWaPermission = !hasPermission;
          _waStatuses = parsed;
          _loadingStatuses = false;
        });
      } else {
        setState(() {
          _needsWaPermission = true;
          _loadingStatuses = false;
        });
      }
    } catch (_) {
      setState(() {
        _needsWaPermission = true;
        _loadingStatuses = false;
      });
    }
  }

  Future<void> _requestWhatsAppFolderAccess() async {
    try {
      final granted = await _platformChannel.invokeMethod<bool>('requestWhatsAppAccess');
      if (granted == true) {
        await _loadWhatsAppStatuses();
      } else {
        _showSnack('يرجى الضغط على "استخدام هذا المجلد" في أسفل الشاشة لمنح الصلاحية', isError: true);
      }
    } catch (_) {
      _showSnack('تعذر فتح منتقي المجلدات', isError: true);
    }
  }

  Future<void> _saveWhatsAppStatus(StatusItem item) async {
    try {
      final saved = await _platformChannel.invokeMethod<bool>('saveWhatsAppStatus', {
        'uri': item.uriOrPath,
        'name': item.name,
        'isVideo': item.isVideo,
        'isSaf': item.isSaf,
      });
      if (saved == true) {
        _showSnack('تم حفظ الحالة في المعرض (ألبوم BASHAR) بنجاح!');
      } else {
        _showSnack('تعذر حفظ الحالة، حاول مرة أخرى', isError: true);
      }
    } catch (_) {
      _showSnack('حدث خطأ أثناء حفظ الحالة', isError: true);
    }
  }

  bool _isDirectVideoUrl(String candidate) {
    final lower = candidate.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) return false;
    if (lower.contains('.mp4') || lower.contains('.mov') || lower.contains('.m3u8') || lower.contains('video')) {
      return true;
    }
    return false;
  }

  String? _extractMediaUrl(dynamic data) {
    if (data == null) return null;
    if (data is String) {
      String clean = data.replaceAll(r'&', '&').replaceAll(r'\/', '/');
      if (_isDirectVideoUrl(clean) && !clean.contains('<html')) {
        return clean;
      }
      final mediaRegex = RegExp(
        r'''(https?://[^"'\s<>\]+\.(?:mp4|m3u8|mov)[^"'\s<>\]*)''',
        caseSensitive: false,
      );
      final match = mediaRegex.firstMatch(clean);
      if (match != null) return match.group(1)!;

      final srcRegex = RegExp(r'''<(?:video|source)[^>]+src=["']([^"']+)["']''', caseSensitive: false);
      final srcMatch = srcRegex.firstMatch(clean);
      if (srcMatch != null && srcMatch.group(1)!.startsWith('http')) {
        return srcMatch.group(1)!.replaceAll('&amp;', '&');
      }
      return null;
    }

    if (data is Map) {
      const priorityKeys = [
        'url', 'downloadUrl', 'download_url', 'hdplay', 'play', 'wmplay',
        'videoUrl', 'video_url', 'link', 'media_url', 'hd', 'sd', 'src'
      ];
      for (final key in priorityKeys) {
        final val = data[key];
        if (val is String && val.startsWith('http')) {
          return val.replaceAll(r'&', '&').replaceAll(r'\/', '/');
        }
      }
      for (final nestedKey in ['data', 'result', 'response', 'media', 'video', 'info', 'items']) {
        if (data[nestedKey] != null) {
          final nested = _extractMediaUrl(data[nestedKey]);
          if (nested != null) return nested;
        }
      }
      for (final listKey in ['picker', 'formats', 'medias', 'links', 'videos', 'qualities']) {
        if (data[listKey] is List) {
          for (final item in (data[listKey] as List).reversed) {
            final nested = _extractMediaUrl(item);
            if (nested != null) return nested;
          }
        }
      }
    }

    if (data is List) {
      for (final item in data) {
        final nested = _extractMediaUrl(item);
        if (nested != null) return nested;
      }
    }
    return null;
  }

  Future<String?> _tryCobalt(String endpoint, String inputUrl) async {
    try {
      final response = await http
          .post(
            Uri.parse(endpoint),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
            },
            body: jsonEncode({
              'url': inputUrl,
              'videoQuality': '1080',
              'vQuality': '1080',
              'tiktokH265': false,
              'isNoTTWatermark': true,
              'filenamePattern': 'basic',
            }),
          )
          .timeout(const Duration(seconds: 18));

      if (response.statusCode == 200 || response.statusCode == 201) {
        return _extractMediaUrl(jsonDecode(response.body));
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _tryPlatformEndpoints(String inputUrl, String platformId) async {
    if (platformId == 'tiktok' || inputUrl.contains('tiktok.com')) {
      try {
        final res = await http
            .post(
              Uri.parse('https://www.tikwm.com/api/'),
              body: {'url': inputUrl, 'hd': '1'},
            )
            .timeout(const Duration(seconds: 15));
        if (res.statusCode == 200) {
          final json = jsonDecode(res.body);
          if (json['code'] == 0 && json['data'] != null) {
            final hdUrl = json['data']['hdplay'];
            final playUrl = json['data']['play'];
            if (hdUrl is String && hdUrl.startsWith('http')) return hdUrl;
            if (playUrl is String && playUrl.startsWith('http')) return playUrl;
          }
        }
      } catch (_) {}
    }

    final candidates = <Map<String, dynamic>>[
      {
        'url': 'https://api.snapsave.app/v1/parse',
        'json': true,
        'body': {'url': inputUrl},
      },
      {
        'url': 'https://snapinsta.app/api/ajaxSearch',
        'json': false,
        'body': {'q': inputUrl, 't': 'media', 'lang': 'en'},
      },
      {
        'url': 'https://snapsave.app/action.php?lang=en',
        'json': false,
        'body': {'url': inputUrl},
      },
    ];

    for (final candidate in candidates) {
      try {
        http.Response res;
        if (candidate['json'] == true) {
          res = await http
              .post(
                Uri.parse(candidate['url'] as String),
                headers: {
                  'Accept': 'application/json',
                  'Content-Type': 'application/json',
                  'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/124.0.0.0 Mobile Safari/537.36',
                },
                body: jsonEncode(candidate['body']),
              )
              .timeout(const Duration(seconds: 15));
        } else {
          res = await http
              .post(
                Uri.parse(candidate['url'] as String),
                headers: {
                  'Content-Type': 'application/x-www-form-urlencoded',
                  'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/124.0.0.0 Mobile Safari/537.36',
                },
                body: candidate['body'] as Map<String, String>,
              )
              .timeout(const Duration(seconds: 15));
        }

        if (res.statusCode == 200 && res.body.isNotEmpty) {
          try {
            final extractedJson = _extractMediaUrl(jsonDecode(res.body));
            if (extractedJson != null) return extractedJson;
          } catch (_) {
            final extractedText = _extractMediaUrl(res.body);
            if (extractedText != null) return extractedText;
          }
        }
      } catch (_) {}
    }

    return null;
  }

  Future<String?> _tryPageMeta(String inputUrl) async {
    try {
      final res = await http
          .get(
            Uri.parse(inputUrl),
            headers: {
              'User-Agent': 'facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)',
              'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode == 200 && res.body.isNotEmpty) {
        final body = res.body.replaceAll(r'&', '&').replaceAll(r'\/', '/');
        final ogVideo = RegExp(
          r'''<meta[^>]+property=["']og:video(?::secure_url|:url)?["'][^>]+content=["']([^"']+)["']''',
          caseSensitive: false,
        ).firstMatch(body);
        if (ogVideo != null && ogVideo.group(1)!.startsWith('http')) {
          return ogVideo.group(1)!.replaceAll('&amp;', '&');
        }
        return _extractMediaUrl(body);
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _resolveDirectVideoUrl(String inputUrl, String platformId) async {
    final cobaltEndpoints = [
      'https://api.cobalt.tools/api/json',
      'https://cobalt-api.kwiatekmiki.com/api/json',
      'https://cobalt.canine.tools/api/json',
      'https://kityune.imput.net/api/json',
      'https://co.wuk.sh/api/json',
    ];

    for (final endpoint in cobaltEndpoints) {
      final url = await _tryCobalt(endpoint, inputUrl);
      if (url != null) return url;
    }

    final platformUrl = await _tryPlatformEndpoints(inputUrl, platformId);
    if (platformUrl != null) return platformUrl;

    final metaUrl = await _tryPageMeta(inputUrl);
    if (metaUrl != null) return metaUrl;

    if (inputUrl.toLowerCase().contains('.mp4')) {
      return inputUrl;
    }

    return null;
  }

  Future<void> _startDownloadProcess() async {
    final url = _cleanUrl(_urlController.text);
    _urlController.text = url;

    if (url.isEmpty || !url.startsWith('http')) {
      _showSnack('يرجى إدخال رابط منشور صحيح يبدأ بـ http أو https', isError: true);
      return;
    }

    FocusScope.of(context).unfocus();
    final currentPlatform = _platforms[_selectedPlatformIndex];

    setState(() {
      _isLoading = true;
      _progress = 0.0;
      _isSuccess = false;
      _statusMessage = 'جاري جلب الفيديو من ${currentPlatform.name} بدون علامة مائية...';
    });

    try {
      await _requestPermissions();

      final directUrl = await _resolveDirectVideoUrl(url, currentPlatform.id);
      if (directUrl == null) {
        setState(() {
          _isLoading = false;
          _statusMessage = 'تعذر استخراج رابط فيديو حقيقي لهذا المنشور حالياً. جرّب منشوراً عاماً أو أعد المحاولة.';
        });
        return;
      }

      setState(() {
        _statusMessage = 'جاري تنزيل ملف الفيديو الفعلي إلى المعرض...';
      });

      final tempDir = await getTemporaryDirectory();
      final fileName = 'BASHAR_${currentPlatform.id}_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final tempFilePath = '${tempDir.path}/$fileName';

      final dio = Dio(
        BaseOptions(
          headers: {
            'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/124.0.0.0 Mobile Safari/537.36',
            'Referer': url,
          },
          followRedirects: true,
        ),
      );

      await dio.download(
        directUrl,
        tempFilePath,
        onReceiveProgress: (received, total) {
          if (total != -1) {
            setState(() {
              _progress = received / total;
            });
          }
        },
      );

      final downloadedFile = File(tempFilePath);
      if (!await downloadedFile.exists() || await downloadedFile.length() < 10240) {
        if (await downloadedFile.exists()) await downloadedFile.delete();
        setState(() {
          _isLoading = false;
          _statusMessage = 'الملف الذي استجاب غير صالح كفيديو حقيقي (تأكد أن المنشور عام ومتاح).';
        });
        return;
      }

      final headerBytes = await downloadedFile.openRead(0, 128).expand((b) => b).toList();
      final headerStr = String.fromCharCodes(headerBytes).trim().toLowerCase();
      if (headerStr.startsWith('<!doctype html') || headerStr.startsWith('<html') || headerStr.startsWith('{"error')) {
        await downloadedFile.delete();
        setState(() {
          _isLoading = false;
          _statusMessage = 'المصدر أعاد صفحة ويب وليس ملف فيديو حقيقياً. أعد المحاولة برابط آخر.';
        });
        return;
      }

      bool savedToGallery = false;
      if (Platform.isAndroid) {
        try {
          final result = await _platformChannel.invokeMethod<bool>('saveVideoToGallery', {
            'filePath': tempFilePath,
            'fileName': fileName,
          });
          savedToGallery = result == true;
        } catch (_) {}
      }

      if (!savedToGallery) {
        final fallbackDir = Directory('/storage/emulated/0/Movies/BASHAR');
        if (!await fallbackDir.exists()) {
          await fallbackDir.create(recursive: true);
        }
        await downloadedFile.copy('${fallbackDir.path}/$fileName');
      }

      try {
        if (await downloadedFile.exists()) await downloadedFile.delete();
      } catch (_) {}

      setState(() {
        _isLoading = false;
        _progress = 1.0;
        _isSuccess = true;
        _statusMessage = 'تم حفظ الفيديو في المعرض بنجاح! (ألبوم BASHAR)';
      });
      _showSnack('تم حفظ الفيديو في المعرض بنجاح!');
    } on SocketException {
      setState(() {
        _isLoading = false;
        _statusMessage = 'لا يوجد اتصال بالإنترنت.';
      });
    } catch (e) {
      setState(() {
        _isLoading = false;
        _statusMessage = 'تعذر تنزيل الفيديو، أعد المحاولة.';
      });
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        backgroundColor: isError ? Colors.redAccent : const Color(0xFF059669),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _launchExternalUrl(String urlString) async {
    final uri = Uri.parse(urlString);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _showSnack('تعذر فتح الرابط', isError: true);
    }
  }

  Widget _buildWhatsAppStatusSection() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF25D366).withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.chat_bubble_rounded, color: Color(0xFF25D366), size: 20),
                  SizedBox(width: 8),
                  Text(
                    'حالات واتساب المشاهدة (صور وفيديوهات)',
                    style: TextStyle(color: Color(0xFF25D366), fontWeight: FontWeight.bold, fontSize: 13.5),
                  ),
                ],
              ),
              IconButton(
                onPressed: _loadWhatsAppStatuses,
                icon: const Icon(Icons.refresh_rounded, color: Color(0xFF25D366)),
                tooltip: 'تحديث الحالات',
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_loadingStatuses)
            const Padding(
              padding: EdgeInsets.all(24.0),
              child: Center(child: CircularProgressIndicator(color: Color(0xFF25D366))),
            )
          else if (_needsWaPermission)
            Column(
              children: [
                const Text(
                  'لإظهار صور وفيديوهات حالات واتساب وحفظها في المعرض، اضغط على الزر أدناه ثم اختر "استخدام هذا المجلد" (Use this folder):',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _requestWhatsAppFolderAccess,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF25D366),
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('منح صلاحية مجلد حالات واتساب', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            )
          else if (_waStatuses.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text(
                'لا توجد حالات حالياً. افتح تطبيق واتساب وشاهد الصور أو الفيديوهات أولاً ثم اضغط على زر التحديث بالأعلى.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60, fontSize: 13),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _waStatuses.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 1.35,
              ),
              itemBuilder: (context, idx) {
                final item = _waStatuses[idx];
                return Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B1120),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            item.isVideo ? Icons.videocam_rounded : Icons.image_rounded,
                            color: item.isVideo ? const Color(0xFF38BDF8) : const Color(0xFF25D366),
                            size: 24,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              item.isVideo ? 'حالة فيديو' : 'حالة صورة',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white38, fontSize: 11),
                      ),
                      SizedBox(
                        width: double.infinity,
                        height: 34,
                        child: FilledButton.icon(
                          onPressed: () => _saveWhatsAppStatus(item),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF25D366),
                            foregroundColor: Colors.black,
                            padding: EdgeInsets.zero,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.download_rounded, size: 18),
                          label: const Text('حفظ في المعرض', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activePlatform = _platforms[_selectedPlatformIndex];
    final isWhatsAppTab = activePlatform.id == 'whatsapp';

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'BASHAR',
          style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2, fontSize: 22),
        ),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 10.0),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'اختر القسم للتنزيل:',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white70),
                      ),
                      const SizedBox(height: 12),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _platforms.length,
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 1.15,
                        ),
                        itemBuilder: (context, index) {
                          final item = _platforms[index];
                          final isSelected = index == _selectedPlatformIndex;
                          return InkWell(
                            onTap: () {
                              setState(() {
                                _selectedPlatformIndex = index;
                                _statusMessage = '';
                                _isSuccess = false;
                              });
                              if (item.id == 'whatsapp') {
                                _loadWhatsAppStatuses();
                              }
                            },
                            borderRadius: BorderRadius.circular(16),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              decoration: BoxDecoration(
                                color: isSelected ? item.color.withOpacity(0.18) : const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: isSelected ? item.color : Colors.white10,
                                  width: isSelected ? 2 : 1,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(item.icon, color: item.color, size: 28),
                                  const SizedBox(height: 6),
                                  Text(
                                    item.name,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                      color: isSelected ? Colors.white : Colors.white70,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 20),
                      if (isWhatsAppTab)
                        _buildWhatsAppStatusSection()
                      else ...[
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: activePlatform.color.withOpacity(0.4)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(activePlatform.icon, color: activePlatform.color, size: 20),
                                  const SizedBox(width: 8),
                                  Text(
                                    'تنزيل فيديو من ${activePlatform.name} (بدون علامة مائية)',
                                    style: TextStyle(
                                      color: activePlatform.color,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _urlController,
                                textDirection: TextDirection.ltr,
                                decoration: InputDecoration(
                                  hintText: activePlatform.hint,
                                  hintTextDirection: TextDirection.ltr,
                                  hintStyle: const TextStyle(color: Colors.white30, fontSize: 13),
                                  filled: true,
                                  fillColor: const Color(0xFF0B1120),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide.none,
                                  ),
                                  suffixIcon: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (_urlController.text.isNotEmpty)
                                        IconButton(
                                          icon: const Icon(Icons.clear_rounded, color: Colors.white54, size: 20),
                                          onPressed: () {
                                            setState(() {
                                              _urlController.clear();
                                            });
                                          },
                                        ),
                                      IconButton(
                                        icon: Icon(Icons.content_paste_rounded, color: activePlatform.color),
                                        tooltip: 'لصق الرابط',
                                        onPressed: _pasteFromClipboard,
                                      ),
                                    ],
                                  ),
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                              const SizedBox(height: 16),
                              SizedBox(
                                width: double.infinity,
                                height: 52,
                                child: FilledButton.icon(
                                  onPressed: _isLoading ? null : _startDownloadProcess,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF0284C7),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                  ),
                                  icon: _isLoading
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                                        )
                                      : const Icon(Icons.download_for_offline_rounded),
                                  label: Text(
                                    _isLoading ? 'جاري التنزيل إلى المعرض...' : 'تنزيل الفيديو الآن',
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (_isLoading || _statusMessage.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: _isSuccess ? Colors.greenAccent.withOpacity(0.5) : Colors.white10,
                              ),
                            ),
                            child: Column(
                              children: [
                                if (_isLoading && _progress > 0) ...[
                                  LinearProgressIndicator(
                                    value: _progress,
                                    borderRadius: BorderRadius.circular(8),
                                    minHeight: 8,
                                    color: const Color(0xFF38BDF8),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    '${(_progress * 100).toStringAsFixed(0)}%',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                  ),
                                  const SizedBox(height: 6),
                                ],
                                Text(
                                  _statusMessage,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: _isSuccess ? Colors.greenAccent : Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              const Divider(color: Colors.white12),
              const SizedBox(height: 6),
              const Text(
                'تطوير وبرمجة: BASHAR',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _launchExternalUrl('https://wa.me/967773332124'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF25D366),
                        side: const BorderSide(color: Color(0xFF25D366)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.chat_rounded, size: 20),
                      label: const Text('واتساب', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _launchExternalUrl('https://www.instagram.com/sjn5t?gwpx=OTA0N2N1c250dGU3'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFE1306C),
                        side: const BorderSide(color: Color(0xFFE1306C)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.camera_alt_rounded, size: 20),
                      label: const Text('إنستغرام', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
