import 'online_contract.dart';

DateTime Function() _steadyClock() {
  final epoch = DateTime.now(), watch = Stopwatch()..start();
  return () => epoch.add(watch.elapsed);
}

class _OnlineMember {
  _OnlineMember(this.id, this.token, this.created) : seen = created;
  final String id, token;
  final DateTime created;
  DateTime seen;
  OnlineStage stage = OnlineStage.requested;
  String? offer, answer;
}
class _OnlineRoom {
  _OnlineRoom(this.id, this.director, this.invitation, this.created) : directorSeen = created;
  final String id, director;
  String invitation;
  final DateTime created;
  DateTime directorSeen;
  final members = <String, _OnlineMember>{};
  bool muted = false, admitsGuests = true;
}

/// Ephemeral remote authority. No media forwarding, accounts, location or
/// persistence. Director and every guest have distinct, room-scoped secrets.
class OnlineAuthority {
  OnlineAuthority({required String provisioningToken, this.roomCapacity = 4,
    this.guestCapacity = 5, DateTime Function()? clock})
      : _provisioning = onlineId(provisioningToken), _clock = clock ?? _steadyClock() {
    if (roomCapacity < 1 || roomCapacity > 4 || guestCapacity < 1 || guestCapacity > 5) {
      throw ArgumentError('Invalid trial capacity');
    }
  }
  final String _provisioning;
  final int roomCapacity, guestCapacity;
  final DateTime Function() _clock;
  final _rooms = <String, _OnlineRoom>{};
  bool _closed = false;
  int get rooms => _rooms.length;

  void expire() {
    final now = _clock();
    _rooms.removeWhere((_, room) => now.difference(room.created) >= const Duration(hours: 4) ||
      now.difference(room.directorSeen) >= const Duration(seconds: 45));
    for (final room in _rooms.values) {
      room.members.removeWhere((_, member) => now.difference(member.seen) >= const Duration(seconds: 45) ||
        (member.stage != OnlineStage.active && now.difference(member.created) >= const Duration(seconds: 90)));
    }
  }

  OnlineDirectorCredentials create(String? provisioning) {
    expire();
    if (_closed) throw const OnlineFault(410, 'service_closed');
    if (!onlineSecretMatches(_provisioning, provisioning)) throw const OnlineFault(401, 'unauthorized');
    if (_rooms.length >= roomCapacity) throw const OnlineFault(409, 'room_capacity');
    final room = _OnlineRoom(onlineSecret(), onlineSecret(), onlineSecret(), _clock());
    _rooms[room.id] = room;
    return OnlineDirectorCredentials(room.id, room.director, room.invitation);
  }

  _OnlineRoom _room(String id) {
    expire();
    final room = _rooms[id];
    if (_closed || room == null) throw const OnlineFault(410, 'room_unavailable');
    return room;
  }
  _OnlineRoom _director(String id, String? token) {
    final room = _room(id);
    if (!onlineSecretMatches(room.director, token)) throw const OnlineFault(401, 'unauthorized');
    room.directorSeen = _clock();
    return room;
  }
  _OnlineMember _member(_OnlineRoom room, String id, String? token) {
    final member = room.members[id];
    if (member == null || !onlineSecretMatches(member.token, token)) throw const OnlineFault(401, 'unauthorized');
    member.seen = _clock();
    return member;
  }

  OnlineGuestCredentials join(String roomId, String? invitation) {
    final room = _room(roomId);
    if (!room.admitsGuests || !onlineSecretMatches(room.invitation, invitation)) {
      throw const OnlineFault(401, 'invitation_unavailable');
    }
    if (room.members.length >= guestCapacity) throw const OnlineFault(409, 'guest_capacity');
    final member = _OnlineMember(onlineSecret(), onlineSecret(), _clock());
    room.members[member.id] = member;
    return OnlineGuestCredentials(roomId, member.id, member.token);
  }

  String rotateInvitation(String roomId, String? token) {
    final room = _director(roomId, token);
    room.invitation = onlineSecret();
    room.admitsGuests = true;
    return room.invitation;
  }
  void lockInvitation(String roomId, String? token) { _director(roomId, token).admitsGuests = false; }
  List<OnlineMemberView> directorStatus(String roomId, String? token) => List.unmodifiable(
    _director(roomId, token).members.values.map((m) =>
      OnlineMemberView(m.id, m.stage, m.stage == OnlineStage.answered ? m.answer : null)));
  void authenticateDirector(String roomId, String? token) { _director(roomId, token); }
  void authenticateGuest(String roomId, String memberId, String? token) { _member(_room(roomId), memberId, token); }

  void offer(String roomId, String? token, String memberId, String sdp) {
    final member = _director(roomId, token).members[memberId];
    if (member == null || member.stage != OnlineStage.requested) throw const OnlineFault(409, 'offer_not_current');
    member.offer = requireOnlineAudioSdp(sdp, sendOnly: true);
    member.stage = OnlineStage.offered;
  }

  OnlineGuestView guestStatus(String roomId, String id, String? token) {
    final room = _room(roomId);
    final member = _member(room, id, token);
    return OnlineGuestView(member.stage, member.stage == OnlineStage.offered ? member.offer : null, room.muted);
  }
  void answer(String roomId, String id, String? token, String sdp) {
    final member = _member(_room(roomId), id, token);
    if (member.stage != OnlineStage.offered) throw const OnlineFault(409, 'answer_not_current');
    member.answer = requireOnlineAudioSdp(sdp, sendOnly: false);
    member.offer = null;
    member.stage = OnlineStage.answered;
  }
  void activate(String roomId, String? token, String memberId) {
    final member = _director(roomId, token).members[memberId];
    if (member == null || member.stage != OnlineStage.answered) throw const OnlineFault(409, 'answer_not_current');
    member.answer = null;
    member.stage = OnlineStage.active;
  }
  void setMuted(String roomId, String? token, bool muted) { _director(roomId, token).muted = muted; }
  void remove(String roomId, String? token, String memberId) { _director(roomId, token).members.remove(memberId); }
  void leave(String roomId, String id, String? token) {
    final room = _room(roomId);
    _member(room, id, token);
    room.members.remove(id);
  }
  void end(String roomId, String? token) {
    _director(roomId, token);
    _rooms.remove(roomId);
  }
  void close() { _closed = true; _rooms.clear(); }
}
