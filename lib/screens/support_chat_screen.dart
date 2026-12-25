import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import '../services/media_service.dart';
import '../theme/app_theme.dart';
import '../utils/loyalty_helper.dart';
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
      final rawPhone = (prefs.getString('phone') ?? '').trim();
      if (rawPhone.isEmpty) {
        if (mounted) {
          setState(() => _initError =
              'Не удалось определить номер телефона. Выполните вход заново.');
        }
        return;
      }

      final phone = normalizeTmPhone(rawPhone) ?? rawPhone;
      if (mounted) setState(() => _myPhone = phone);

      final rooms = FirebaseFirestore.instance.collection('chat_rooms');
      final List<String> parts = ['admin', phone]..sort();
      final String canonicalRoomId = 'private_${parts[0]}_${parts[1]}';
      final canonicalRef = rooms.doc(canonicalRoomId);

      // 1. Сначала проверяем единый канонический roomId (идентичен CRM chat_helper.dart)
      final canonicalDoc = await canonicalRef.get();
      if (canonicalDoc.exists) {
        if (mounted) setState(() => _roomId = canonicalRoomId);
        return;
      }

      // 2. Fallback для старых комнат: однопольный запрос без составного индекса
      final query = await rooms
          .where('participants', arrayContains: phone)
          .get();

      for (final doc in query.docs) {
        final d = doc.data();
        if (d['type'] == 'private') {
          if (mounted) setState(() => _roomId = doc.id);
          return;
        }
      }

      // 3. Создаём единую каноническую комнату с merge: true (защита от дублей)
      await canonicalRef.set(
        {
          'type': 'private',
          'client_phone': phone,
          'participants': parts,
          'created_at': FieldValue.serverTimestamp(),
          'last_message': 'Чат начат',
          'last_message_time': FieldValue.serverTimestamp(),
          'unread_count': 0,
          'last_sender': phone,
        },
        SetOptions(merge: true),
      );
      if (mounted) setState(() => _roomId = canonicalRoomId);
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
    final c = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? c.danger : null,
      ),
    );
  }

  void _showAttachmentPicker() {
    final c = context.appColors;
    final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: c.accent.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.photo_library_outlined, color: c.accentText),
                ),
                title: Text('Фото из галереи',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: c.textPrimary)),
                subtitle:
                    Text('До 15 МБ', style: TextStyle(color: c.textSecondary)),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImage(ImageSource.gallery);
                },
              ),
              if (isMobile)
                ListTile(
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: c.accent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.camera_alt_outlined, color: c.accentText),
                  ),
                  title: Text('Сделать фото',
                      style: TextStyle(
                          fontWeight: FontWeight.w600, color: c.textPrimary)),
                  subtitle: Text('Камера устройства',
                      style: TextStyle(color: c.textSecondary)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _pickImage(ImageSource.camera);
                  },
                ),
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: c.accent.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.description_outlined, color: c.accentText),
                ),
                title: Text('Документ / Файл',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: c.textPrimary)),
                subtitle: Text('PDF, Word, Excel, архивы (до 15 МБ)',
                    style: TextStyle(color: c.textSecondary)),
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
      final c = context.appColors;
      return Padding(
        padding: const EdgeInsets.only(bottom: 6.0),
        child: Text(
          '(устаревшее вложение)',
          style: TextStyle(
            fontSize: 12,
            fontStyle: FontStyle.italic,
            color: c.textSecondary,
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
    final c = context.appColors;
    final Color bubbleColor = isMe
        ? (isDark ? c.accent.withOpacity(0.22) : c.accent.withOpacity(0.11))
        : c.surface;
    final Color bubbleBorder = isMe
        ? c.accent.withOpacity(isDark ? 0.42 : 0.28)
        : c.border;
    final Color textColor = c.textPrimary;
    final Color timeColor = c.textSecondary;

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
          borderRadius: BorderRadius.circular(14).copyWith(
            bottomRight:
                isMe ? const Radius.circular(4) : const Radius.circular(14),
            bottomLeft:
                !isMe ? const Radius.circular(4) : const Radius.circular(14),
          ),
          border: Border.all(color: bubbleBorder, width: 1),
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
                        ? c.textSecondary
                        : (data['is_read'] == true ? c.accentText : timeColor),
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
    final c = context.appColors;

    return Container(
      margin: const EdgeInsets.only(bottom: 8.0, left: 4.0, right: 4.0),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border),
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
                color: c.accent.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.description_outlined, color: c.accentText),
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
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  MediaService.formatFileSize(att.fileSize),
                  style: TextStyle(
                    fontSize: 11,
                    color: c.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(Icons.close, color: c.danger),
            onPressed: () => setState(() => _pendingAttachment = null),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    final c = context.appColors;
    final canSend = !_isSendingAction &&
        (_controller.text.trim().isNotEmpty || _pendingAttachment != null);

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: Text(
          'Чат с поддержкой',
          style: AppTheme.displayStyle(fontSize: 19, color: c.textPrimary),
        ),
      ),
      body: _initError != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Text(
                  _initError!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c.danger),
                ),
              ),
            )
          : _roomId == null
              ? Center(child: CircularProgressIndicator(color: c.accent))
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
                            return Center(
                                child: CircularProgressIndicator(
                                    color: c.accent));
                          }
                          final messages = snapshot.data!.docs;
                          if (messages.isEmpty) {
                            return Center(
                              child: Text(
                                'Напишите нам — мы на связи!',
                                style: TextStyle(color: c.textSecondary),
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
                                        vertical: 14.0,
                                        horizontal: 16.0,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Divider(
                                              color: c.border,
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
                                              color: c.surfaceSubtle,
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              border:
                                                  Border.all(color: c.border),
                                            ),
                                            child: Text(
                                              _getDateSeparatorText(dt),
                                              style: TextStyle(
                                                color: c.textSecondary,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: Divider(
                                              color: c.border,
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
                    Container(
                      decoration: BoxDecoration(
                        color: c.surface,
                        border:
                            Border(top: BorderSide(color: c.border, width: 1)),
                      ),
                      child: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildPendingPreview(isDark),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  IconButton(
                                    icon: Icon(
                                      Icons.attach_file_rounded,
                                      color: c.textSecondary,
                                    ),
                                    tooltip: 'Прикрепить фото или документ',
                                    onPressed: _showAttachmentPicker,
                                  ),
                                  Expanded(
                                    child: TextField(
                                      controller: _controller,
                                      style: TextStyle(color: c.textPrimary),
                                      decoration: InputDecoration(
                                        hintText: _pendingAttachment != null
                                            ? 'Подпись к файлу...'
                                            : 'Сообщение...',
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 10,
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
                                    backgroundColor:
                                        canSend ? c.accent : c.border,
                                    child: IconButton(
                                      icon: Icon(
                                        Icons.send_rounded,
                                        color: canSend
                                            ? Colors.white
                                            : c.textSecondary,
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
                    ),
                  ],
                ),
    );
  }
}
