import 'dart:async';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../coordination/coordination_room.dart';
import '../coordination/coordination_models.dart';
import '../coordination/guest_location_share.dart';
import '../scenes/scene_engine.dart';
import '../session/webrtc_room.dart';

enum CoordinationLanguage { en, tr, fa, ar }

class CoordinationCopy {
  const CoordinationCopy(this.language);
  final CoordinationLanguage language;
  String t(String en, String tr, String fa, String ar) => switch (language) {
    CoordinationLanguage.en => en, CoordinationLanguage.tr => tr,
    CoordinationLanguage.fa => fa, CoordinationLanguage.ar => ar,
  };
  TextDirection get direction => language == CoordinationLanguage.fa ||
    language == CoordinationLanguage.ar ? TextDirection.rtl : TextDirection.ltr;
  String get title => t('Group coordination', 'Grup koordinasyonu', 'مدیریت گروه', 'تنسيق المجموعة');
  String get meeting => t('Meeting point', 'Buluşma noktası', 'نقطه تجمع', 'نقطة التجمع');
  String get notice => t('Announcement', 'Duyuru', 'اطلاعیه', 'إعلان');
  String get questions => t('Questions', 'Sorular', 'سؤال‌ها', 'الأسئلة');
  String get location => t('Optional location', 'İsteğe bağlı konum', 'موقعیت اختیاری', 'الموقع الاختياري');
  String get clear => t('Clear', 'Temizle', 'پاک کردن', 'مسح');
  String get failed => t('Action unavailable. Check room and input.', 'İşlem kullanılamıyor. Odayı ve girdiyi kontrol edin.',
    'عملیات ممکن نیست. جلسه و ورودی را بررسی کنید.', 'الإجراء غير متاح. تحقق من الجلسة والمدخلات.');
  String get stop => t('Stop sharing location', 'Konum paylaşımını durdur', 'توقف اشتراک موقعیت', 'إيقاف مشاركة الموقع');
  String get share => t('Share my approximate location', 'Yaklaşık konumumu paylaş', 'اشتراک موقعیت تقریبی من', 'مشاركة موقعي التقريبي');
  String shareState(GuestShareState state) => switch (state) {
    GuestShareState.off => t('Off', 'Kapalı', 'خاموش', 'متوقف'),
    GuestShareState.requesting => t('Requesting permission', 'İzin isteniyor', 'درخواست مجوز', 'طلب الإذن'),
    GuestShareState.waiting => t('Waiting for a fresh fix', 'Güncel konum bekleniyor', 'در انتظار موقعیت تازه', 'بانتظار موقع حديث'),
    GuestShareState.sharing => t('Sharing', 'Paylaşılıyor', 'در حال اشتراک', 'تتم المشاركة'),
    GuestShareState.unavailable => t('Unavailable — enable again manually', 'Kullanılamıyor — elle yeniden açın', 'در دسترس نیست؛ دوباره فعال کنید', 'غير متاح — فعّل مجددًا يدويًا'),
  };
}

class _LanguageChoice extends StatelessWidget {
  const _LanguageChoice({required this.value, required this.onChanged});
  final CoordinationLanguage value;
  final ValueChanged<CoordinationLanguage> onChanged;
  @override
  Widget build(BuildContext context) => DropdownButton<CoordinationLanguage>(
    value: value, isExpanded: true, onChanged: (v) { if (v != null) onChanged(v); },
    items: const [
      DropdownMenuItem(value: CoordinationLanguage.en, child: Text('English')),
      DropdownMenuItem(value: CoordinationLanguage.tr, child: Text('Türkçe')),
      DropdownMenuItem(value: CoordinationLanguage.fa, child: Text('فارسی')),
      DropdownMenuItem(value: CoordinationLanguage.ar, child: Text('العربية')),
    ],
  );
}

class DirectorCoordinationPanel extends StatefulWidget {
  const DirectorCoordinationPanel({super.key, required this.room});
  final CoordinationRoom room;

  @override
  State<DirectorCoordinationPanel> createState() => _DirectorCoordinationPanelState();
}

class _DirectorCoordinationPanelState extends State<DirectorCoordinationPanel> {
  CoordinationLanguage _language = CoordinationLanguage.en;
  final _name = TextEditingController(), _details = TextEditingController(),
      _lat = TextEditingController(), _lon = TextEditingController(), _notice = TextEditingController();
  bool _failed = false;
  void _act(VoidCallback action) {
    try { action(); if (mounted) setState(() => _failed = false); }
    catch (_) { if (mounted) setState(() => _failed = true); }
  }
  void _meeting() {
    final lat = _lat.text.trim(), lon = _lon.text.trim();
    if (lat.isEmpty != lon.isEmpty) throw const FormatException('Coordinate pair required');
    widget.room.setMeeting(_name.text, _details.text,
      latitude: lat.isEmpty ? null : double.parse(lat), longitude: lon.isEmpty ? null : double.parse(lon));
  }

  Future<void> _reply(DirectorQuestion question, CoordinationCopy copy) async {
    final controller = TextEditingController();
    try {
      final reply = await showDialog<String>(context: context, builder: (context) =>
        Directionality(textDirection: copy.direction, child: AlertDialog(
          title: Text(copy.t('Private reply', 'Özel yanıt', 'پاسخ خصوصی', 'رد خاص')),
          content: TextField(controller: controller, maxLength: 320, maxLines: 3,
            decoration: InputDecoration(labelText: copy.t('Reply', 'Yanıt', 'پاسخ', 'رد'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context),
              child: Text(copy.t('Cancel', 'İptal', 'لغو', 'إلغاء'))),
            FilledButton(onPressed: () => Navigator.pop(context, controller.text),
              child: Text(copy.t('Send', 'Gönder', 'ارسال', 'إرسال'))),
          ],
        )));
      if (mounted && reply != null) _act(() => widget.room.resolveQuestion(question.memberId, question.question.id, reply: reply));
    } finally { controller.dispose(); }
  }

  @override
  void dispose() {
    for (final c in [_name, _details, _lat, _lon, _notice]) { c.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = CoordinationCopy(_language), room = widget.room, meeting = widget.room.meeting;
    final notice = room.announcement;
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Directionality(
      textDirection: copy.direction, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(copy.title, style: Theme.of(context).textTheme.titleLarge),
        _LanguageChoice(value: _language, onChanged: (v) => setState(() => _language = v)),
        Text(copy.meeting, style: Theme.of(context).textTheme.titleMedium),
        if (meeting != null) ...[
          Text(meeting.name, style: const TextStyle(fontWeight: FontWeight.bold)), Text(meeting.instructions),
          if (meeting.latitude != null) Text('${meeting.latitude!.toStringAsFixed(4)}, ${meeting.longitude!.toStringAsFixed(4)}', textDirection: TextDirection.ltr),
          OutlinedButton(onPressed: () => _act(room.clearMeeting), child: Text(copy.clear)),
        ],
        TextField(controller: _name, maxLength: 80,
          decoration: InputDecoration(labelText: copy.t('Place name', 'Yer adı', 'نام مکان', 'اسم المكان'))),
        TextField(controller: _details, maxLength: 240, maxLines: 2,
          decoration: InputDecoration(labelText: copy.t('Time and instructions (optional)', 'Saat ve açıklama (isteğe bağlı)', 'زمان و توضیحات (اختیاری)', 'الوقت والتعليمات (اختياري)'))),
        TextField(controller: _lat, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: copy.t('Latitude (optional)', 'Enlem (isteğe bağlı)', 'عرض جغرافیایی (اختیاری)', 'خط العرض (اختياري)'))),
        TextField(controller: _lon, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: copy.t('Longitude (optional)', 'Boylam (isteğe bağlı)', 'طول جغرافیایی (اختیاری)', 'خط الطول (اختياري)'))),
        FilledButton(onPressed: () => _act(_meeting), child: Text(copy.t('Publish meeting point', 'Buluşma noktasını yayınla', 'اعلام نقطه تجمع', 'نشر نقطة التجمع'))),
        const Divider(),
        Text(copy.notice, style: Theme.of(context).textTheme.titleMedium),
        if (notice != null) ...[
          Text(notice.text),
          Text(copy.t('Acknowledged: ${room.acknowledgments}', 'Onaylayan: ${room.acknowledgments}',
            'تأیید دریافت: ${room.acknowledgments}', 'تم التأكيد: ${room.acknowledgments}')),
          OutlinedButton(onPressed: () => _act(room.clearAnnouncement), child: Text(copy.clear)),
        ],
        TextField(controller: _notice, maxLength: 320, maxLines: 3,
          decoration: InputDecoration(labelText: copy.notice)),
        FilledButton(onPressed: () => _act(() { room.announce(_notice.text); _notice.clear(); }),
          child: Text(copy.t('Publish announcement', 'Duyuruyu yayınla', 'ارسال اطلاعیه', 'نشر الإعلان'))),
        const Divider(),
        Text(copy.location, style: Theme.of(context).textTheme.titleMedium),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: room.locationAllowed,
          title: Text(copy.t('Allow voluntary shares', 'Gönüllü paylaşıma izin ver', 'اجازه اشتراک داوطلبانه', 'السماح بالمشاركة الطوعية')),
          subtitle: Text(copy.t('Only the director sees current approximate positions.', 'Yalnızca rehber güncel yaklaşık konumu görür.',
            'فقط لیدر موقعیت تقریبی فعلی را می‌بیند.', 'يرى المرشد فقط المواقع التقريبية الحالية.')),
          onChanged: (value) => _act(() => room.setLocationAllowed(value))),
        for (final pos in room.positions) ListTile(contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.location_on_outlined),
          title: Text(copy.t('Guest ${pos.number}', 'Misafir ${pos.number}', 'مسافر ${pos.number}', 'ضيف ${pos.number}')),
          subtitle: Text('${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)} · ±${pos.accuracyMeters.round()} m'
            '${meeting?.latitude != null ? ' · ≈${SceneEngine.distanceMeters(pos.latitude, pos.longitude, meeting!.latitude!, meeting.longitude!).round()} m' : ''}',
            textDirection: TextDirection.ltr)),
        const Divider(),
        Text(copy.questions, style: Theme.of(context).textTheme.titleMedium),
        for (final question in room.questions) Card(child: Padding(padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(copy.t('Guest ${question.number}', 'Misafir ${question.number}', 'مسافر ${question.number}', 'ضيف ${question.number}')),
            Text(question.question.text),
            OutlinedButton(onPressed: () => unawaited(_reply(question, copy)),
              child: Text(copy.t('Reply privately', 'Özel yanıtla', 'پاسخ خصوصی', 'رد بشكل خاص'))),
            TextButton(onPressed: () => _act(() => room.resolveQuestion(question.memberId, question.question.id)),
              child: Text(copy.t('Dismiss', 'Reddet', 'رد سؤال', 'تجاهل'))),
          ]))),
        if (_failed) Semantics(liveRegion: true, child: Text(copy.failed)),
      ]))));
  }
}

class GuestCoordinationPanel extends StatefulWidget {
  const GuestCoordinationPanel({super.key, required this.guest});
  final LanRoomGuest guest;
  @override
  State<GuestCoordinationPanel> createState() => _GuestCoordinationPanelState();
}

class _GuestCoordinationPanelState extends State<GuestCoordinationPanel> {
  CoordinationLanguage _language = CoordinationLanguage.en;
  final _question = TextEditingController();
  bool _busy = false, _failed = false;
  Future<void> _act(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _failed = false; });
    try { await action(); }
    catch (_) { if (mounted) setState(() => _failed = true); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  void dispose() { _question.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final copy = CoordinationCopy(_language), guest = widget.guest;
    final view = guest.coordination, notice = view?.announcement, meeting = view?.meeting, own = view?.question;
    final share = guest.locationShare;
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Directionality(
      textDirection: copy.direction, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(copy.title, style: Theme.of(context).textTheme.titleLarge),
        _LanguageChoice(value: _language, onChanged: (v) => setState(() => _language = v)),
        if (view == null) Text(copy.t('Coordination unavailable', 'Koordinasyon kullanılamıyor', 'مدیریت گروه در دسترس نیست', 'التنسيق غير متاح')),
        if (meeting != null) Semantics(liveRegion: true, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(copy.meeting, style: Theme.of(context).textTheme.titleMedium),
          Text(meeting.name), Text(meeting.instructions),
          if (meeting.latitude != null) Text('${meeting.latitude!.toStringAsFixed(4)}, ${meeting.longitude!.toStringAsFixed(4)}',
            textDirection: TextDirection.ltr),
        ])),
        if (notice != null) ...[
          const Divider(),
          Semantics(liveRegion: true, child: Text(notice.text)),
          FilledButton(onPressed: _busy || notice.acknowledged ? null : () => _act(() => guest.acknowledgeAnnouncement(notice.id)),
            child: Text(notice.acknowledged ? copy.t('Acknowledged', 'Onaylandı', 'تأیید شد', 'تم التأكيد') :
              copy.t('I received this', 'Aldım', 'دریافت کردم', 'تم الاستلام'))),
        ],
        if (view != null) ...[
          const Divider(),
          Text(copy.questions, style: Theme.of(context).textTheme.titleMedium),
          if (own != null) ...[
            Text(own.text),
            Semantics(liveRegion: true, child: Text(switch (own.state) {
              QuestionState.pending => copy.t('Waiting for director', 'Rehber bekleniyor', 'منتظر لیدر', 'بانتظار المرشد'),
              QuestionState.answered => own.reply!,
              QuestionState.dismissed => copy.t('Dismissed', 'Reddedildi', 'رد شد', 'تم التجاهل'),
            })),
            if (own.state == QuestionState.pending) OutlinedButton(
              onPressed: _busy ? null : () => _act(() => guest.withdrawQuestion(own.id)),
              child: Text(copy.t('Withdraw question', 'Soruyu geri çek', 'پس گرفتن سؤال', 'سحب السؤال'))),
          ],
          if (own?.state != QuestionState.pending) ...[
            TextField(controller: _question, maxLength: 240, maxLines: 2,
              decoration: InputDecoration(labelText: copy.t('Ask the director privately', 'Rehbere özel soru', 'سؤال خصوصی از لیدر', 'اسأل المرشد بشكل خاص'))),
            FilledButton(onPressed: _busy ? null : () => _act(() async {
              await guest.askQuestion(_question.text); if (mounted) _question.clear();
            }), child: Text(copy.t('Send question', 'Soru gönder', 'ارسال سؤال', 'إرسال السؤال'))),
          ],
        ],
        const Divider(),
        Text(copy.location, style: Theme.of(context).textTheme.titleMedium),
        Text(copy.t('Off by default. Shares only with the director while foregrounded; stop anytime.',
          'Varsayılan kapalı. Yalnızca uygulama açıkken rehberle paylaşılır; istediğinizde durdurun.',
          'پیش‌فرض خاموش است. فقط در زمان باز بودن برنامه با لیدر به اشتراک می‌رسد؛ هر زمان می‌توانید متوقف کنید.',
          'متوقف افتراضيًا. يُشارك مع المرشد فقط أثناء فتح التطبيق ويمكن إيقافه في أي وقت.')),
        Semantics(liveRegion: true, child: Text(copy.shareState(share?.state ?? GuestShareState.off))),
        if (share?.active == true)
          FilledButton(onPressed: () => unawaited(share!.stop()), child: Text(copy.stop))
        else if (view?.locationAllowed == true)
          OutlinedButton(onPressed: _busy ? null : () => _act(guest.startLocationShare), child: Text(copy.share)),
        if (_failed) Semantics(liveRegion: true, child: Text(copy.failed)),
      ]))));
  }
}
