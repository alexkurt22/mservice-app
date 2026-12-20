import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import '../services/media_service.dart';
import '../widgets/drive_media_widgets.dart';

class _ClientPendingAttachment {
  final File file;
  final String fileName;
  final int fileSize;
  final String mimeType;
  final bool isImage;

  const _ClientPendingAttachment({
    required this.file,
    required this.fileName,
    required this.fileSize,
    required this.mimeType,
    required this.isImage,
  });
}

class SupportChatScreen extends StatefulWidget {
  const SupportChatScreen({super.key});

  @override
  State<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _SupportChatScreenState extends State<SupportChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ImagePicker _imagePicker = ImagePicker();

  String? _myPhone;
  String? _roomId;
  String? _initError;
  bool _isSendingAction = false;
  _ClientPendingAttachment? _pendingAttachment;

  // Защита от повторных записей is_read при каждом скролле
  final Set<String> _markedReadIds = {};

  @override
  void initState() {
    super.initState();
    _initChat();
  }

  Future<void> _initChat() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final phone = prefs.getString('phone');
      if (phone == null || phone.isEmpty) {
        if (mounted) {
          setState(() => _initError = 'Не удалось определить номер телефона. Выполните вход заново.');
        }
        return;
      }

      if (mounted) setState(() => _myPhone = phone);

      final query = await FirebaseFirestore.instance
          .collection('chat_rooms')
          .where('type', isEqualTo: 'private')
          .where('participants', arrayContains: phone)
          .limit(1)
          .get();

      if (query.docs.isNotEmpty) {
        if (mounted) setState(() => _roomId = query.docs.first.id);
      } else {
        final List<String> parts = ['admin', phone]..sort();
        final newRoomId = 'private_${parts[0]}_${parts[1]}';

        await FirebaseFirestore.instance
            .collection('chat_rooms')
            .doc(newRoomId)
            .set({
          'type': 'private',
          'participants': parts,
          'created_at': FieldValue.serverTimestamp(),
          'last_message': 'Чат начат',
          'last_message_time': FieldValue.serverTimestamp(),
          'unread_count': 0,
          'last_sender': phone,
        });
        if (mounted) setState(() => _roomId = newRoomId);
      }
    } catch (e) {
      if (mounted) setState(() => _initError = 'Ошибка подключения к чату: $e');
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red[700] : null,
      ),
    );
  }

  void _showAttachmentPicker() {
    final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Colors.blue,
                  child: Icon(Icons.photo_library, color: Colors.white),
                ),
                title: const Text('Фото из галереи'),
                subtitle: const Text('До 15 МБ'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImage(ImageSource.gallery);
                },
              ),
              if (isMobile)
                ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Colors.teal,
                    child: Icon(Icons.camera_alt, color: Colors.white),
                  ),
                  title: const Text('Сделать фото'),
                  subtitle: const Text('Камера устройства'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _pickImage(ImageSource.camera);
                  },
                ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Colors.deepOrange,
                  child: Icon(Icons.description, color: Colors.white),
                ),
                title: const Text('Документ / Файл'),
                subtitle: const Text('PDF, Word, Excel, архивы (до 15 МБ)'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickDocument();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final pickedFile = await _imagePicker.pickImage(
        source: source,
        imageQuality: 75,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (pickedFile == null) return;

      final file = File(pickedFile.path);
      final size = await MediaService.validateFileSize(file);
      final name = MediaService.sanitizeFileName(
        pickedFile.name.isNotEmpty
            ? pickedFile.name
            : MediaService.extractFileName(file.path),
      );
      final mime = MediaService.guessMimeType(name);

      if (mounted) {
        setState(() {
          _pendingAttachment = _ClientPendingAttachment(
            file: file,
            fileName: name,
            fileSize: size,
            mimeType: mime.startsWith('image/') ? mime : 'image/jpeg',
            isImage: true,
          );
        });
      }
    } on MediaSizeLimitException catch (e) {
      _showSnack(e.toString(), isError: true);
    } catch (e) {
      _showSnack('Ошибка выбора фото: $e', isError: true);
    }
  }

  Future<void> _pickDocument() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
        withData: false,
      );
      if (result == null || result.files.isEmpty) return;

      final picked = result.files.single;
      if (picked.path == null || picked.path!.isEmpty) {
        _showSnack('Не удалось получить путь к файлу', isError: true);
        return;
      }

      final file = File(picked.path!);
      final size = await MediaService.validateFileSize(file);
      final name = MediaService.sanitizeFileName(
        picked.name.isNotEmpty
            ? picked.name
            : MediaService.extractFileName(file.path),
      );
      final mime = MediaService.guessMimeType(name);

      if (mounted) {
        setState(() {
          _pendingAttachment = _ClientPendingAttachment(
            file: file,
            fileName: name,
            fileSize: size,
            mimeType: mime,
            isImage: mime.startsWith('image/'),
          );
        });
      }
    } on MediaSizeLimitException catch (e) {
      _showSnack(e.toString(), isError: true);
    } catch (e) {
      _showSnack('Ошибка выбора файла: $e', isError: true);
    }
  }

  Future<void> _sendMessage() async {
    if (_isSendingAction || _roomId == null) return;
    final text = _controller.text.trim();
    final attachment = _pendingAttachment;

    if (text.isEmpty && attachment == null) return;

    setState(() {
      _isSendingAction = true;
      _pendingAttachment = null;
    });
    _controller.clear();

    try {
      final fallbackLabel = attachment == null
          ? ''
          : (attachment.isImage ? '📷 Фотография' : '📎 ${attachment.fileName}');
      final displayText = text.isNotEmpty ? text : fallbackLabel;

      final msgData = <String, dynamic>{
        'text': displayText,
        'sender_phone': _myPhone,
        'created_at': FieldValue.serverTimestamp(),
        'is_read': false,
      };

      if (attachment != null) {
        msgData['media_status'] = 'uploading';
        msgData['file_name'] = attachment.fileName;
        msgData['mime_type'] = attachment.mimeType;
        msgData['file_size'] = attachment.fileSize;
        msgData['is_image'] = attachment.isImage;
      }

      final roomRef =
          FirebaseFirestore.instance.collection('chat_rooms').doc(_roomId);
      final msgRef = await roomRef.collection('messages').add(msgData);

      await roomRef.update({
        'last_message': displayText,
        'last_message_time': FieldValue.serverTimestamp(),
        'unread_count': FieldValue.increment(1),
        'last_sender': _myPhone,
      });

      if (attachment != null) {
        MediaService.uploadFileToDrive(
          file: attachment.file,
          folder: 'chats',
          customFileName: attachment.fileName,
          targetDocPath: 'chat_rooms/$_roomId/messages/${msgRef.id}',
          waitForResult: false,
        ).catchError((Object e) async {
          await msgRef
              .update({
                'media_status': 'error',
                'media_error': e.toString().replaceFirst('Exception: ', ''),
              })
              .catchError((_) {});
          _showSnack('Ошибка загрузки файла: $e', isError: true);
          return null;
        });
      }
    } catch (e) {
      _showSnack('Ошибка отправки сообщения: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isSendingAction = false);
    }
  }

  void _markIncomingReadIfNeeded(
    DocumentReference msgRef,
    String msgId,
    bool isMe,
    Map<String, dynamic> data,
    bool isSending,
  ) {
    if (isMe || isSending || data['is_read'] == true) return;
    if (_markedReadIds.contains(msgId)) return;
    _markedReadIds.add(msgId);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await msgRef.update({'is_read': true});
        if (_roomId == null) return;
        final roomRef =
            FirebaseFirestore.instance.collection('chat_rooms').doc(_roomId);
        final roomSnap = await roomRef.get();
        final lastSender = roomSnap.data()?['last_sender']?.toString();
        if (lastSender != null &&
            lastSender != _myPhone &&
            (roomSnap.data()?['unread_count'] as int? ?? 0) > 0) {
          await roomRef.update({'unread_count': 0});
        }
      } catch (_) {}
    });
  }

  String _getDateSeparatorText(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final msgDate = DateTime(date.year, date.month, date.day);

    if (msgDate == today) return 'Сегодня';
    if (msgDate == yesterday) return 'Вчера';
    return DateFormat('dd.MM.yyyy').format(date);
  }

  Widget _buildMediaContent(Map<String, dynamic> data, bool isDark) {
    final String driveFileId = (data['drive_file_id'] ?? '').toString().trim();
    final String mediaStatus = (data['media_status'] ?? '').toString();
    final String fileName = (data['file_name'] ?? 'Документ').toString();
    final String? mimeType = data['mime_type']?.toString();
    final int? fileSize = (data['file_size'] as num?)?.toInt();
    final bool isImage = data['is_image'] == true ||
        MediaService.isImageMimeOrName(mimeType, fileName);

    if (driveFileId.isNotEmpty) {
      if (isImage) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: DriveImageWidget(
            fileId: driveFileId,
            width: 220,
            height: 165,
            fit: BoxFit.cover,
            thumbnail: true,
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.only(bottom: 8.0),
        child: DriveDocumentCard(
          fileId: driveFileId,
          fileName: fileName,
          fileSize: fileSize,
          mimeType: mimeType,
          isDark: isDark,
        ),
      );
    }

    if (mediaStatus == 'uploading' || mediaStatus == 'error') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8.0),
        child: MediaUploadStatusBox(
          status: mediaStatus,
          fileName: fileName,
          errorText: data['media_error']?.toString(),
          isDark: isDark,
        ),
      );
    }

    // Безопасная заглушка для старых тестовых сообщений с base64 (без декодирования)
    if (data['image_base64'] != null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6.0),
        child: Text(
          '(устаревшее вложение)',
          style: TextStyle(
            fontSize: 12,
            fontStyle: FontStyle.italic,
            color: isDark ? Colors.white54 : Colors.grey[600],
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildMessageBubble(
    Map<String, dynamic> data,
    String messageId,
    bool isMe,
    DateTime dt,
    bool isSending,
    bool isDark,
  ) {
    final bubbleColor = isMe
        ? (isDark ? Colors.blueGrey[700] : Colors.blue[100])
        : (isDark ? Colors.grey[800] : Colors.white);
    final textColor = isDark ? Colors.white : Colors.black87;
    final timeColor = isDark ? Colors.white54 : Colors.grey[600];

    final String rawText = (data['text'] ?? '').toString();
    final String fileName = (data['file_name'] ?? '').toString();
    final bool hasMedia = (data['drive_file_id'] ?? '').toString().isNotEmpty ||
        data['media_status'] != null ||
        data['image_base64'] != null;
    final bool isDefaultMediaCaption =
        rawText == '📷 Фотография' || (fileName.isNotEmpty && rawText == '📎 $fileName');
    final bool showText = rawText.isNotEmpty && !(hasMedia && isDefaultMediaCaption);

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        padding: const EdgeInsets.all(12),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        decoration: BoxDecoration(
          color: bubbleColor,
          borderRadius: BorderRadius.circular(16).copyWith(
            bottomRight:
                isMe ? const Radius.circular(4) : const Radius.circular(16),
            bottomLeft:
                !isMe ? const Radius.circular(4) : const Radius.circular(16),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.05),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            _buildMediaContent(data, isDark),
            if (showText)
              Text(rawText, style: TextStyle(fontSize: 15, color: textColor)),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isSending ? 'Отправка...' : DateFormat('HH:mm').format(dt),
                  style: TextStyle(fontSize: 11, color: timeColor),
                ),
                if (isMe) ...[
                  const SizedBox(width: 4),
                  Icon(
                    isSending
                        ? Icons.access_time
                        : (data['is_read'] == true
                            ? Icons.done_all
                            : Icons.check),
                    size: 14,
                    color: isSending
                        ? Colors.grey
                        : (data['is_read'] == true
                            ? (isDark ? Colors.blue[300] : Colors.blue[600])
                            : timeColor),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPendingPreview(bool isDark) {
    final att = _pendingAttachment;
    if (att == null) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(bottom: 8.0, left: 4.0, right: 4.0),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[850] : Colors.blueGrey[50],
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          if (att.isImage)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                att.file,
                height: 56,
                width: 56,
                fit: BoxFit.cover,
              ),
            )
          else
            Container(
              height: 48,
              width: 48,
              decoration: BoxDecoration(
                color: Colors.deepOrange.withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.description, color: Colors.deepOrange),
            ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  att.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  MediaService.formatFileSize(att.fileSize),
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? Colors.white60 : Colors.grey[600],
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, color: Colors.red),
            onPressed: () => setState(() => _pendingAttachment = null),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canSend = !_isSendingAction &&
        (_controller.text.trim().isNotEmpty || _pendingAttachment != null);

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text(
          'Чат с поддержкой',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: isDark ? Colors.grey[900] : Colors.blueGrey[900],
        foregroundColor: Colors.white,
        elevation: 1,
      ),
      body: _initError != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Text(
                  _initError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            )
          : _roomId == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(
                      child: StreamBuilder<QuerySnapshot>(
                        stream: FirebaseFirestore.instance
                            .collection('chat_rooms')
                            .doc(_roomId)
                            .collection('messages')
                            .orderBy('created_at', descending: true)
                            .snapshots(),
                        builder: (context, snapshot) {
                          if (!snapshot.hasData) {
                            return const Center(
                                child: CircularProgressIndicator());
                          }
                          final messages = snapshot.data!.docs;
                          if (messages.isEmpty) {
                            return const Center(
                              child: Text(
                                'Напишите нам — мы на связи!',
                                style: TextStyle(color: Colors.grey),
                              ),
                            );
                          }

                          return ListView.builder(
                            reverse: true,
                            padding: const EdgeInsets.only(top: 10, bottom: 20),
                            itemCount: messages.length,
                            itemBuilder: (ctx, i) {
                              final data =
                                  messages[i].data() as Map<String, dynamic>;
                              final messageId = messages[i].id;
                              final bool isMe = data['sender_phone'] == _myPhone;
                              final Timestamp? ts =
                                  data['created_at'] as Timestamp?;
                              final DateTime dt = ts?.toDate() ?? DateTime.now();
                              final bool isSending = ts == null;

                              _markIncomingReadIfNeeded(
                                messages[i].reference,
                                messageId,
                                isMe,
                                data,
                                isSending,
                              );

                              bool showDate = false;
                              if (i == messages.length - 1) {
                                showDate = true;
                              } else if (!isSending) {
                                final prevTs = (messages[i + 1].data()
                                        as Map<String, dynamic>)['created_at']
                                    as Timestamp?;
                                if (prevTs != null &&
                                    prevTs.toDate().day != dt.day) {
                                  showDate = true;
                                }
                              }

                              return Column(
                                children: [
                                  if (showDate)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 16.0,
                                        horizontal: 16.0,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Divider(
                                              color: isDark
                                                  ? Colors.grey[700]
                                                  : Colors.grey[300],
                                              thickness: 1,
                                            ),
                                          ),
                                          Container(
                                            margin: const EdgeInsets.symmetric(
                                                horizontal: 12.0),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isDark
                                                  ? Colors.grey[800]
                                                  : Colors.grey[200],
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            child: Text(
                                              _getDateSeparatorText(dt),
                                              style: TextStyle(
                                                color: isDark
                                                    ? Colors.white70
                                                    : Colors.blueGrey,
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: Divider(
                                              color: isDark
                                                  ? Colors.grey[700]
                                                  : Colors.grey[300],
                                              thickness: 1,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  _buildMessageBubble(
                                    data,
                                    messageId,
                                    isMe,
                                    dt,
                                    isSending,
                                    isDark,
                                  ),
                                ],
                              );
                            },
                          );
                        },
                      ),
                    ),
                    SafeArea(
                      top: false,
                      child: Container(
                        padding: const EdgeInsets.all(8.0),
                        decoration: BoxDecoration(
                          color: Theme.of(context).cardColor,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.05),
                              blurRadius: 10,
                              offset: const Offset(0, -5),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildPendingPreview(isDark),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                IconButton(
                                  icon: Icon(
                                    Icons.attach_file,
                                    color: isDark
                                        ? Colors.grey[400]
                                        : Colors.grey[600],
                                  ),
                                  tooltip: 'Прикрепить фото или документ',
                                  onPressed: _showAttachmentPicker,
                                ),
                                Expanded(
                                  child: TextField(
                                    controller: _controller,
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white
                                          : Colors.black87,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: _pendingAttachment != null
                                          ? 'Подпись к файлу...'
                                          : 'Сообщение...',
                                      hintStyle: TextStyle(
                                        color: isDark
                                            ? Colors.white54
                                            : Colors.grey,
                                      ),
                                      filled: true,
                                      fillColor: isDark
                                          ? Colors.grey[800]
                                          : Colors.grey[100],
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 10,
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(24),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                    maxLines: 3,
                                    minLines: 1,
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                CircleAvatar(
                                  radius: 22,
                                  backgroundColor: canSend
                                      ? (isDark
                                          ? Colors.blue[700]
                                          : Colors.blue[600])
                                      : Colors.grey,
                                  child: IconButton(
                                    icon: const Icon(
                                      Icons.send,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                    onPressed: canSend ? _sendMessage : null,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}
