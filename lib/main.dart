import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:pdf/widgets.dart' as pw;
import 'package:rex/splash_screen.dart';
import 'package:share_plus/share_plus.dart';
import 'package:docx_template/docx_template.dart';
import 'package:flutter/services.dart' show rootBundle, Clipboard, ClipboardData;
import 'package:url_launcher/url_launcher.dart';
import 'package:cross_file/cross_file.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  runApp(RexApp(prefs: prefs));
}

class ApiConfig {
  static const String apiKey = 'df184ac7-0146-4f8c-a906-6cb5720f5941';
  static const String apiEndpoint = 'https://api.sambanova.ai/v1';
  static const String model = 'Meta-Llama-3.1-8B-Instruct';
}

class RexApp extends StatefulWidget {
  final SharedPreferences prefs;
  const RexApp({Key? key, required this.prefs}) : super(key: key);

  @override
  State<RexApp> createState() => _RexAppState();
}

class _RexAppState extends State<RexApp> {
  Color _accentColor = const Color(0xFF1565C0);
  double _fontSize = 16.0;
  bool _autoSaveChat = false;
  bool _offlineMode = false;

  @override
  void initState() {
    super.initState();
    final intColor = widget.prefs.getInt('accentColor');
    if (intColor != null) _accentColor = Color(intColor);
    _fontSize = widget.prefs.getDouble('fontSize') ?? 16.0;
    _autoSaveChat = widget.prefs.getBool('autoSaveChat') ?? false;
    _offlineMode = widget.prefs.getBool('offlineMode') ?? false;
  }

  void _updateSettings({Color? accent, double? fontSize, bool? autoSave, bool? offline}) async {
    setState(() {
      if (accent != null) _accentColor = accent;
      if (fontSize != null) _fontSize = fontSize;
      if (autoSave != null) _autoSaveChat = autoSave;
      if (offline != null) _offlineMode = offline;
    });
    if (accent != null) await widget.prefs.setInt('accentColor', _accentColor.value);
    if (fontSize != null) await widget.prefs.setDouble('fontSize', _fontSize);
    if (autoSave != null) await widget.prefs.setBool('autoSaveChat', _autoSaveChat);
    if (offline != null) await widget.prefs.setBool('offlineMode', _offlineMode);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Rex - AI Assistant',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(primaryColor: _accentColor, colorScheme: ColorScheme.fromSeed(seedColor: _accentColor)),
      home: SplashScreen(nextScreen: ChatScreen(
        prefs: widget.prefs,
        onSettingsChanged: _updateSettings,
        initialAccent: _accentColor,
        initialFontSize: _fontSize,
        initialAutoSave: _autoSaveChat,
        initialOffline: _offlineMode,
      )),
    );
  }
}

class ChatMessage {
  final String text;
  final bool isUser;
  final Uint8List? imageData;
  final String id;
  ChatMessage({required this.text, this.isUser = false, this.imageData, String? id}) : id = id ?? DateTime.now().microsecondsSinceEpoch.toString();
}

class ChatScreen extends StatefulWidget {
  final SharedPreferences prefs;
  final void Function({Color? accent, double? fontSize, bool? autoSave, bool? offline}) onSettingsChanged;
  final Color initialAccent;
  final double initialFontSize;
  final bool initialAutoSave;
  final bool initialOffline;

  const ChatScreen({Key? key, required this.prefs, required this.onSettingsChanged, required this.initialAccent, required this.initialFontSize, required this.initialAutoSave, required this.initialOffline}) : super(key: key);

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final List<ChatMessage> messages = [];
  final TextEditingController _controller = TextEditingController();
  final FlutterTts flutterTts = FlutterTts();
  String? _currentlySpeakingText;
  bool _isLoading = false;
  bool _isDarkMode = false;
  String _selectedLanguage = 'en-US';
  final ScrollController _scrollController = ScrollController();

  final Set<int> _selectedMessages = {};
  bool _selectionMode = false;

  late stt.SpeechToText _speech;
  bool _speechAvailable = false;
  bool _isListening = false;

  Color _accentColor = const Color(0xFF1565C0);
  double _fontSize = 16.0;
  bool _autoSaveChat = false;
  bool _offlineMode = false;

  final Map<String, String> _cannedResponses = {
    'hello': 'Hello! I am Rex, your offline assistant. Ask me about features or say hi.',
    'help': 'I can answer basic questions offline: greetings, features, and small tips.',
    'joke': 'Why did the developer go broke? Because he used up all his cache! 😂',
    'who are you': 'I am Rex — an AI assistant running in offline mode.'
  };

  @override
  void initState() {
    super.initState();
    _speech = stt.SpeechToText();
    _initSpeech();

    _accentColor = widget.initialAccent;
    _fontSize = widget.initialFontSize;
    _autoSaveChat = widget.initialAutoSave;
    _offlineMode = widget.initialOffline;

    try {
      flutterTts.setCompletionHandler(() {
        setState(() {
          _currentlySpeakingText = null;
        });
      });
      flutterTts.setErrorHandler((msg) {
        setState(() {
          _currentlySpeakingText = null;
        });
      });
    } catch (_) {}
  }

  Future<void> _initSpeech() async {
    try {
      _speechAvailable = await _speech.initialize(onStatus: (s) {}, onError: (e) {});
      setState(() {});
    } catch (_) {
      _speechAvailable = false;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    try {
      flutterTts.stop();
    } catch (_) {}
    super.dispose();
  }

  Future<void> _speak(String text) async {
    if (_currentlySpeakingText == text) {
      await flutterTts.stop();
      setState(() {
        _currentlySpeakingText = null;
      });
      return;
    }

    try {
      await flutterTts.stop();
    } catch (_) {}
    await flutterTts.setLanguage(_selectedLanguage);
    await flutterTts.setPitch(1.0);
    await flutterTts.setSpeechRate(0.9);

    setState(() {
      _currentlySpeakingText = text;
    });
    await flutterTts.speak(text);
  }

  Future<void> _sendMessage(String text) async {
    if (text.trim().isEmpty) return;
    setState(() {
      messages.insert(0, ChatMessage(text: text.trim(), isUser: true));
      _isLoading = true;
    });
    _controller.clear();
    _scrollToBottom();

    if (_offlineMode) {
      final reply = _findCannedReply(text);
      await Future.delayed(const Duration(milliseconds: 400));
      setState(() {
        messages.insert(0, ChatMessage(text: reply, isUser: false));
        _isLoading = false;
      });
      return;
    }

    try {
      final response = await http.post(
        Uri.parse("${ApiConfig.apiEndpoint}/chat/completions"),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${ApiConfig.apiKey}',
        },
        body: jsonEncode({
          "model": ApiConfig.model,
          "messages": [
            {
              "role": "system",
              "content":
              "You are Rex, an AI assistant. Keep answers short and concise unless user asks for detailed explanation."
            },
            {"role": "user", "content": text}
          ],
          "max_tokens": 200
        }),
      ).timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        String reply = '';
        try {
          if (data is Map && data['choices'] is List && data['choices'].isNotEmpty) {
            final first = data['choices'][0];
            if (first is Map) {
              reply = (first['message']?['content'] ?? first['text'] ?? '').toString();
            }
          }
        } catch (_) {}
        if (reply.isEmpty) reply = 'Received empty response from API.';
        setState(() {
          messages.insert(0, ChatMessage(text: reply, isUser: false));
        });
      } else {
        setState(() {
          messages.insert(0, ChatMessage(text: "API Error ${response.statusCode}: ${response.body}"));
        });
      }
    } on TimeoutException {
      setState(() {
        messages.insert(0, ChatMessage(text: "Request timed out. Please try again."));
      });
    } catch (e) {
      final reply = _findCannedReply(text);
      setState(() {
        messages.insert(0, ChatMessage(text: reply, isUser: false));
      });
    } finally {
      setState(() {
        _isLoading = false;
      });
      _scrollToBottom();
    }
  }

  String _findCannedReply(String userText) {
    final lower = userText.toLowerCase();
    for (final k in _cannedResponses.keys) {
      if (lower.contains(k)) return _cannedResponses[k]!;
    }
    return "I'm offline and couldn't reach the server. Try again when you're online.";
  }

  Future<void> _scrollToBottom() async {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      try {
        _scrollController.animateTo(
          _scrollController.position.minScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      } catch (_) {
        try {
          _scrollController.jumpTo(_scrollController.position.minScrollExtent);
        } catch (_) {}
      }
    });
  }

  Future<void> _clearChat() async {
    if (messages.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear Chat'),
        content: const Text('Are you sure you want to clear the chat?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel', style: TextStyle(color: Colors.blueAccent, backgroundColor: Colors.transparent, fontWeight: FontWeight.bold)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear', style: TextStyle(color: Colors.red, backgroundColor: Colors.transparent, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirm ?? false) {
      setState(() {
        messages.clear();
        _selectedMessages.clear();
        _selectionMode = false;
      });
    }
  }

  Future<void> _generateDocument(String topic, {bool isDocx = false}) async {
    if (topic.trim().isEmpty) return;
    setState(() => _isLoading = true);

    try {
      final prompt = 'Write a well-structured document about "${topic}" with headings and sections.';
      final docText = await _callSambaNova(prompt);

      if (isDocx) {
        final docxData = await _createDocx(topic, docText);
        await Share.shareXFiles([XFile.fromData(docxData, name: "${topic}.docx")]);
      } else {
        final pdfData = await _createPdf(topic, docText);
        await Share.shareXFiles([XFile.fromData(pdfData, name: "${topic}.pdf")]);
      }
    } catch (e) {
      setState(() {
        messages.insert(0, ChatMessage(text: "Document generation failed: $e"));
      });
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _generateDocumentFromChat({bool isDocx = false}) async {
    if (messages.isEmpty) return;
    String fullChat = messages.reversed.map((m) => "${m.isUser ? "You" : "Rex"}: ${m.text}").join("\n\n");
    await _generateDocument(fullChat, isDocx: isDocx);
  }

  Future<String> _callSambaNova(String prompt) async {
    final response = await http.post(
      Uri.parse("${ApiConfig.apiEndpoint}/chat/completions"),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${ApiConfig.apiKey}',
      },
      body: jsonEncode({
        "model": ApiConfig.model,
        "messages": [
          {
            "role": "system",
            "content": "You are Rex, an AI assistant. Keep answers short and concise unless user asks for detailed explanation."
          },
          {"role": "user", "content": prompt}
        ],
        "max_tokens": 1200
      }),
    ).timeout(const Duration(seconds: 25));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      try {
        if (data is Map && data['choices'] is List && data['choices'].isNotEmpty) {
          final first = data['choices'][0];
          if (first is Map) return first['message']?['content'] ?? '';
        }
      } catch (_) {}
      return '';
    } else {
      throw Exception('API Error: ${response.body}');
    }
  }

  Future<Uint8List> _createPdf(String title, String content) async {
    final pdf = pw.Document();
    pdf.addPage(pw.MultiPage(build: (context) => [
      pw.Text(title, style: const pw.TextStyle(fontSize: 24)),
      pw.SizedBox(height: 8),
      pw.Text(content)
    ]));
    return pdf.save();
  }

  Future<Uint8List> _createDocx(String title, String content) async {
    final bytes = await rootBundle.load('assets/template.docx');
    final docx = await DocxTemplate.fromBytes(bytes.buffer.asUint8List());
    final d = Content();
    d.add(TextContent("title", title));
    d.add(TextContent("content", content));
    final fileBytes = await docx.generate(d);
    return Uint8List.fromList(fileBytes!);
  }

  Widget _linkifySelectable(String text, Color color) {
    final urlRegex = RegExp(r'(https?:\/\/[^\s]+)', caseSensitive: false);
    final matches = urlRegex.allMatches(text);
    if (matches.isEmpty) return SelectableText(text, style: TextStyle(color: color, fontSize: _fontSize));

    List<InlineSpan> spans = [];
    int start = 0;
    for (final match in matches) {
      if (match.start > start) {
        spans.add(TextSpan(text: text.substring(start, match.start), style: TextStyle(color: color, fontSize: _fontSize)));
      }
      final url = text.substring(match.start, match.end);
      spans.add(WidgetSpan(
        child: GestureDetector(
          onTap: () async {
            final uri = Uri.parse(url);
            if (await canLaunchUrl(uri)) await launchUrl(uri, mode: LaunchMode.externalApplication);
          },
          child: Text(url, style: const TextStyle(color: Colors.blue, decoration: TextDecoration.underline)),
        ),
      ));
      start = match.end;
    }
    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start), style: TextStyle(color: color, fontSize: _fontSize)));
    }

    return SelectableText.rich(TextSpan(children: spans), showCursor: true, cursorColor: Colors.black, toolbarOptions: const ToolbarOptions(copy: true, selectAll: true));
  }

  void _showQuickActions(int index) {
    final m = messages[index];
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copy'),
              onTap: () {
                Navigator.pop(context);
                Clipboard.setData(ClipboardData(text: m.text));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied to clipboard')));
              },
            ),
            ListTile(
              leading: const Icon(Icons.share),
              title: const Text('Share'),
              onTap: () {
                Navigator.pop(context);
                Share.share(m.text);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete),
              title: const Text('Delete'),
              onTap: () {
                Navigator.pop(context);
                setState(() {
                  messages.removeAt(index);
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<Uint8List> _callSambaNovaImage(String prompt) async {
    final response = await http.post(
      Uri.parse("${ApiConfig.apiEndpoint}/images/generate"),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${ApiConfig.apiKey}',
      },
      body: jsonEncode({
        "prompt": prompt,
        "size": "1024x1024",
        "num_images": 1,
      }),
    ).timeout(const Duration(seconds: 25));
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final dynamic firstImage = (data is Map && data['images'] is List && data['images'].isNotEmpty) ? data['images'][0] : null;
      if (firstImage is String) {
        try {
          return base64Decode(firstImage);
        } catch (e) {
          throw Exception('Image data is not valid base64.');
        }
      } else {
        throw Exception('Image API returned unexpected structure.');
      }
    } else {
      throw Exception('Image API Error: ${response.body}');
    }
  }

  void _toggleListening() async {
    if (!_speechAvailable) return;
    if (_isListening) {
      await _speech.stop();
      setState(() { _isListening = false; });
    } else {
      final available = await _speech.initialize(onStatus: (status) {}, onError: (e) {});
      if (!available) return;
      setState(() { _isListening = true; });
      _speech.listen(onResult: (result) {
        setState(() {
          _controller.text = result.recognizedWords;
          _controller.selection = TextSelection.fromPosition(TextPosition(offset: _controller.text.length));
        });
      });
    }
  }

  Widget _buildMessageBubble(ChatMessage m, Color color, Color textColor, int index) {
    bool _isHovering = false;
    return StatefulBuilder(
      builder: (context, setHover) {
        final isSelected = _selectedMessages.contains(index);
        return MouseRegion(
          onEnter: (_) => setHover(() => _isHovering = true),
          onExit: (_) => setHover(() => _isHovering = false),
          child: GestureDetector(
            onLongPress: () {
              _showQuickActions(index);
            },
            onTap: () {
              if (_selectionMode) {
                setState(() {
                  if (isSelected) {
                    _selectedMessages.remove(index);
                    if (_selectedMessages.isEmpty) _selectionMode = false;
                  } else {
                    _selectedMessages.add(index);
                  }
                });
              }
            },
            onSecondaryTap: () {
              _showQuickActions(index);
            },
            onLongPressStart: (_) {
              if (!_selectionMode) {
                setState(() {
                  _selectionMode = true;
                  _selectedMessages.add(index);
                });
              }
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              transform: _isHovering ? Matrix4.translationValues(0, -2, 0) : Matrix4.identity(),
              decoration: BoxDecoration(
                color: isSelected ? _accentColor.withOpacity(0.25) : color,
                borderRadius: BorderRadius.circular(12),
                boxShadow: _isHovering ? [const BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 2))] : [],
              ),
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
              margin: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(child: _linkifySelectable(m.text, textColor)),
                      const SizedBox(width: 6),
                      IconButton(
                        icon: Icon(_currentlySpeakingText == m.text ? Icons.stop : Icons.volume_up, size: 20, color: textColor),
                        onPressed: () => _speak(m.text),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                  if (m.imageData != null)
                    Padding(padding: const EdgeInsets.only(top: 8), child: Image.memory(m.imageData!)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _openSettings() async {
    final res = await Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(
      initialAccent: _accentColor,
      initialFontSize: _fontSize,
      initialAutoSave: _autoSaveChat,
      initialOffline: _offlineMode,
    )));

    if (res != null && res is Map<String, dynamic>) {
      setState(() {
        _accentColor = res['accent'] ?? _accentColor;
        _fontSize = res['fontSize'] ?? _fontSize;
        _autoSaveChat = res['autoSave'] ?? _autoSaveChat;
        _offlineMode = res['offline'] ?? _offlineMode;
      });
      widget.onSettingsChanged(accent: _accentColor, fontSize: _fontSize, autoSave: _autoSaveChat, offline: _offlineMode);
    }
  }

  void _showVoiceAndLanguageDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Voice & Language Selection'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: const Text('Male'),
                  onTap: () {
                    flutterTts.setVoice({'name': 'male', 'locale': _selectedLanguage});
                    Navigator.pop(context);
                  },
                ),
                ListTile(
                  title: const Text('Female'),
                  onTap: () {
                    flutterTts.setVoice({'name': 'female', 'locale': _selectedLanguage});
                    Navigator.pop(context);
                  },
                ),
                ListTile(
                  title: const Text('System Default'),
                  onTap: () {
                    flutterTts.setVoice({'name': '', 'locale': _selectedLanguage});
                    Navigator.pop(context);
                  },
                ),
                const Divider(),
                const Text('Select Language:', style: TextStyle(fontWeight: FontWeight.bold)),
                ListTile(
                  title: const Text('English (US)'),
                  onTap: () {
                    setState(() => _selectedLanguage = 'en-US');
                    Navigator.pop(context);
                  },
                ),
                ListTile(
                  title: const Text('Hindi'),
                  onTap: () {
                    setState(() => _selectedLanguage = 'hi-IN');
                    Navigator.pop(context);
                  },
                ),
                ListTile(
                  title: const Text('Spanish'),
                  onTap: () {
                    setState(() => _selectedLanguage = 'es-ES');
                    Navigator.pop(context);
                  },
                ),
                ListTile(
                  title: const Text('French'),
                  onTap: () {
                    setState(() => _selectedLanguage = 'fr-FR');
                    Navigator.pop(context);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _generateImage() async {
    final promptController = TextEditingController();
    final prompt = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Generate Image/Wallpaper/Logo'),
        content: TextField(
          controller: promptController,
          decoration: const InputDecoration(hintText: "Enter prompt..."),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(context, promptController.text), child: const Text('Generate')),
        ],
      ),
    );

    if (prompt == null) return;
    final trimmed = prompt.trim();
    if (trimmed.isEmpty) return;

    setState(() => _isLoading = true);
    try {
      final imageBytes = await _callSambaNovaImage(trimmed);
      setState(() {
        messages.insert(0, ChatMessage(text: "Generated Image: $trimmed",imageData: imageBytes));
      });
    } catch (e) {
      setState(() {
        messages.insert(0, ChatMessage(text: "Image generation failed: $e"));
      });
    } finally {
      setState(() => _isLoading = false);
      _scrollToBottom();
    }
  }

  @override
  Widget build(BuildContext context) {
    final appBlue = _accentColor;
    return Scaffold(
      appBar: AppBar(
        title: _selectionMode ? Text('${_selectedMessages.length} selected') : const Text('Rex - AI Assistant', style: TextStyle(color: Colors.white)),
        backgroundColor: appBlue,
        actions: [
          if (_selectionMode) IconButton(
            icon: const Icon(Icons.delete, color: Colors.white),
            onPressed: () {
              final toDelete = _selectedMessages.toList()..sort((a,b) => b.compareTo(a));
              setState(() {
                for (final i in toDelete) {
                  if (i >=0 && i < messages.length) messages.removeAt(i);
                }
                _selectedMessages.clear();
                _selectionMode = false;
              });
            },
          ),
          IconButton(
            icon: Icon(_isDarkMode ? Icons.light_mode : Icons.dark_mode, color: Colors.white),
            onPressed: () {
              setState(() => _isDarkMode = !_isDarkMode);
            },
          ),
          IconButton(
            icon: const Icon(Icons.info_outline, color: Colors.white),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AboutScreen())),
          ),
          IconButton(
            icon: const Icon(Icons.settings, color: Colors.white),
            onPressed: _openSettings,
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, color: Colors.white),
            onSelected: (value) {
              if (value == 'voice') _showVoiceAndLanguageDialog();
              else if (value == 'pdf') _generateDocumentFromChat(isDocx: false);
              else if (value == 'docx') _generateDocumentFromChat(isDocx: true);
              else if (value == 'image') _generateImage();
              else if (value == 'clear') _clearChat();
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'voice', child: Text('Voice & Language Selection')),
              const PopupMenuItem(value: 'pdf', child: Text('Generate PDF')),
              const PopupMenuItem(value: 'docx', child: Text('Generate DOCX')),
              const PopupMenuItem(value: 'image', child: Text('Generate Image')),
              const PopupMenuItem(value: 'clear', child: Text('Clear Chat')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? const Center(child: Text('No messages yet. Say hi!'))
                : ListView.builder(
              controller: _scrollController,
              reverse: true,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.all(12.0),
              itemCount: messages.length,
              itemBuilder: (context, index) {
                final m = messages[index];
                final color = m.isUser ? appBlue : (_isDarkMode ? Colors.grey[800]! : Colors.grey.shade300);
                final textColor = m.isUser ? Colors.white : (_isDarkMode ? Colors.white70 : Colors.black87);

                return Align(
                  alignment: m.isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.7),
                    child: _buildMessageBubble(m, color, textColor, index),
                  ),
                );
              },
            ),
          ),
          if (_isLoading) Padding(padding: const EdgeInsets.all(8.0), child: CircularProgressIndicator(color: appBlue)),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: _isDarkMode ? Colors.black : Colors.white,
            child: Row(
              children: [
                IconButton(
                  icon: Icon(_isListening ? Icons.mic : Icons.mic_none, color: appBlue),
                  onPressed: _toggleListening,
                ),
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    decoration: BoxDecoration(
                      color: _isDarkMode ? Colors.grey[900]!.withOpacity(0.8) : Colors.white.withOpacity(0.9),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(color: _isDarkMode ? Colors.blueGrey : Colors.grey.shade400, width: 1.2),
                      boxShadow: [
                        BoxShadow(color: _isDarkMode ? appBlue.withOpacity(0.2) : Colors.grey.withOpacity(0.2), blurRadius: 8, offset: const Offset(0, 4)),
                      ],
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: TextField(
                      controller: _controller,
                      style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black87, fontSize: _fontSize),
                      cursorColor: appBlue,
                      decoration: InputDecoration(hintText: 'Type a message...', hintStyle: TextStyle(color: _isDarkMode ? Colors.white60 : Colors.grey[600]), border: InputBorder.none),
                      onSubmitted: (_) => _sendMessage(_controller.text),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: () => _sendMessage(_controller.text),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: _isDarkMode ? [Colors.blueAccent, Colors.blue] : [appBlue.withOpacity(0.9), appBlue], begin: Alignment.topLeft, end: Alignment.bottomRight),
                      boxShadow: [BoxShadow(color: _isDarkMode ? Colors.blueAccent.withOpacity(0.5) : appBlue.withOpacity(0.3), blurRadius: 8, offset: const Offset(0, 4))],
                    ),
                    child: const Icon(Icons.send, color: Colors.white, size: 24),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  final Color initialAccent;
  final double initialFontSize;
  final bool initialAutoSave;
  final bool initialOffline;
  const SettingsScreen({Key? key, required this.initialAccent, required this.initialFontSize, required this.initialAutoSave, required this.initialOffline}) : super(key: key);

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late Color _accent;
  late double _fontSize;
  late bool _autoSave;
  late bool _offline;

  final List<Color> _presetColors = [
    const Color(0xFF1565C0),
    Colors.green,
    Colors.purple,
    Colors.orange,
    Colors.red,
  ];

  @override
  void initState() {
    super.initState();
    _accent = widget.initialAccent;
    _fontSize = widget.initialFontSize;
    _autoSave = widget.initialAutoSave;
    _offline = widget.initialOffline;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Accent Color', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Row(
              children: _presetColors.map((c) => GestureDetector(
                onTap: () => setState(() => _accent = c),
                child: Container(margin: const EdgeInsets.only(right: 8), width: 40, height: 40, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(8), border: Border.all(color: _accent == c ? Colors.black : Colors.transparent, width: 2))),
              )).toList(),
            ),
            const SizedBox(height: 16),
            const Text('Font Size', style: TextStyle(fontWeight: FontWeight.bold)),
            Slider(value: _fontSize, min: 12, max: 22, divisions: 10, label: _fontSize.toStringAsFixed(0), onChanged: (v) => setState(() => _fontSize = v)),
            const SizedBox(height: 8),
            SwitchListTile(title: const Text('Auto-save chat (local)'), value: _autoSave, onChanged: (v) => setState(() => _autoSave = v)),
            SwitchListTile(title: const Text('Offline mode (use canned replies)'), value: _offline, onChanged: (v) => setState(() => _offline = v)),
            const Spacer(),
            Row(
              children: [
                Expanded(child: ElevatedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  backgroundColor: Colors.transparent,
                  color: Colors.blueAccent
                ),
                ))),
                const SizedBox(width: 12),
                Expanded(child: ElevatedButton(onPressed: () => Navigator.pop(context, {'accent': _accent, 'fontSize': _fontSize, 'autoSave': _autoSave, 'offline': _offline}), child: const Text('Save',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  backgroundColor: Colors.transparent,
                  color: Colors.green
                ),
                ))),
              ],
            )
          ],
        ),
      ),
    );
  }
}

class AboutScreen extends StatelessWidget {
  const AboutScreen({Key? key}) : super(key: key);

  final String linkedInUrl = 'https://www.linkedin.com/in/kaushalsingh2002';
  final String email = 'mailto:kaushalsingh03112002@gmail.com';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('About'), backgroundColor: RexApp == null ? const Color(0xFF1565C0) : Colors.blue),
      body: Container(
        color: Colors.white,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              elevation: 4,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              color: const Color(0xFF1565C0),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  children: const [
                    Text('Assistant: Rex', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white)),
                    SizedBox(height: 8),
                    Text('Developer: Kaushal', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: const Color(0xFF1565C0), side: const BorderSide(color: Color(0xFF1565C0), width: 2), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)), padding: const EdgeInsets.symmetric(vertical: 14), elevation: 0),
              icon: const Icon(Icons.link),
              label: const Text('LinkedIn Profile'),
              onPressed: () async {
                final uri = Uri.parse(linkedInUrl);
                if (await canLaunchUrl(uri)) await launchUrl(uri);
              },
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: const Color(0xFF1565C0), side: const BorderSide(color: Color(0xFF1565C0), width: 2), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)), padding: const EdgeInsets.symmetric(vertical: 14), elevation: 0),
              icon: const Icon(Icons.email),
              label: const Text('Send Email'),
              onPressed: () async {
                final uri = Uri.parse(email);
                if (await canLaunchUrl(uri)) await launchUrl(uri);
              },
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.all(8),
              color: const Color(0xFF1565C0).withOpacity(0.1),
              child: const Column(
                children: [
                  Text('Version: 1.1.0', style: TextStyle(fontSize: 14, color: Colors.black87)),
                  SizedBox(height: 4),
                  Text('This app is in BETA and still under development', style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: Colors.black87), textAlign: TextAlign.center),
                ],
              ),
            )
          ],
        ),
      ),
    );
  }
}
