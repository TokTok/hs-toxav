# Group calls

This is a design for audio and video calls with more than one other person in
hs-toxav, the Haskell implementation of Tox calls. It's a draft for review.
Once we agree on it, the protocol section becomes the spec.

## Scope

A call can be any group of people: a whole NGC group, some people from one,
friends, or a mix. Calls are built on NGC groups. We leave out conference audio
(c-toxcore's `groupav.c`): few people use it, and it can't carry video.

No other client supports group calls yet. We define a versioned protocol and
document it so other clients can implement it.

One-to-one calls do not change and remain compatible with c-toxcore clients.
hs-toxav does not depend on toxcore. The client passes packets in and out and
manages group membership.

Version 1 allows at most 16 people in a call. [Growing later](#growing-later)
explains why and how calls could get larger.

## Rooms

Every call happens in a room, which is an NGC group. There are two kinds:

- A regular NGC group room for a call with everyone in that group.
- A call room: a private NGC group created for a single call containing only
  invited peers.

NGC already gives every two peers a direct connection, through NATs or TCP
relays, with each packet encrypted for its peer. Each peer has a key in the
group, and there are roles: founder, moderator, user and observer.

### Call rooms are private, joined directly

Call rooms are private groups and are not announced in the DHT. To join a
private group, a client needs the group ID, the password, and a member key and
address. The c-toxcore API obtains these from a friend invite, but the protocol
does not require friendship. Our invite includes these details for several
members. Any recipient can join through any listed member without searching the
DHT, even after the inviter leaves.

The c-toxcore API does not support direct joins yet. We will add a direct join
function to hs-toxcore that accepts these details.

### Call rooms in the client

A call room is not a normal group. The client does not show call rooms in the
group list or save them. You leave the room when you hang up or stay alone in
the room for a while. The room disappears once everyone leaves.

## Who's who

In a call room, peers generate a fresh key and pick a display name. Names prove
nothing, because anyone with the password can join as "Alice".

When joining a call room, send each `Capable` friend an `IAm` message with a
hash of the room ID and your room key. Send `IAm` to friends coming online
during the call as well. Receivers store these hashes until the call ends. A
friend in the room hashes the room ID with each member key to recognise you.
Friends outside the room do not know the room ID and only learn that you joined
some call.

The rule is simple: in a call room, you know who someone is if and only if
they're your friend. Everyone else shows as unknown, whoever invited them. The
names an `Invite` lists are what the inviter claims, until you're in the room.

## Rules are the room's

Calls have no separate rules. They follow the room rules set and signed by NGC.
In a call room, the peer starting the call is the founder.

| In the room       | In its call |
| ----------------- | ----------- |
| Voice state, role | Who may send audio and video: those who may speak in the room. Observers listen and watch. |
| Kick              | Disconnects them from the call too. NGC has no ban, so in a call room the founder's client also changes the password to keep them out, and sends invites that are still pending again with the new one. |
| Peer limit        | In a call room, how many people may join it. A call never has more than 16 people, whatever the room's limit, and anyone else is told it's full. |
| Password          | In a call room, who can get in. Whoever has it can pass it on by inviting. |
| Founder leaving   | This is common, e.g. when a phone dies. So the founder's client makes the first few people it knows moderators, and they can still kick. Only the password can't change any more. If someone who was kicked keeps coming back, the call moves to a new call room. |
| Privacy           | People in a call connect to each other directly, so they learn each other's IP addresses. |

NGC delivers custom packets regardless of sender role. Receivers enforce voice
rules by dropping audio and video from peers without speaking permission.

## Inviting

An `Invite` can go over any way of reaching someone: a lossless friend packet
to a friend, or a private custom packet to someone in a shared group, whether
they're friends or not.

An `Invite` contains the call ID, protocol version, video flag, current member
names, and opaque room bytes for the client. For a call room, those bytes encode
the group ID, password, and the keys and addresses of the inviter plus up to
three other members. The recipient tries these peers in turn until a peer
responds and shares the full member list. The invite remains valid while any
listed peer stays in the call. For friends, the invite also includes an NGC
group invite so c-toxcore clients can join via the existing API while the
inviter remains present.

Clients supporting group calls announce support via `Capable`. We only invite
capable peers, because other clients cannot answer.

Ringing stops when the inviter sends `Cancel` or after one minute. The recipient
can send `Decline`, and peers already in a call decline as busy. Clients
deduplicate repeated invites and rate-limit invites per peer. If an invite leads
to a room without the expected call, the client leaves within seconds.

This covers the main use cases:

- A subgroup creates a call room and invites members through the shared group.
  The rest of the group never learns about the call.
- Any participant can invite an external friend directly.
- Adding a third person to a one-to-one call creates a call room for the two
  original peers and moves the call there once the third peer joins. If both
  sides add someone simultaneously, the room with the lower call ID wins and the
  other side invites the new guest there.
- A whole-group call uses the group room directly without invites.

## The experience

Invites ring the recipient like a one-to-one call and show the current
participants before answering. Missed invites stay available while the call
continues. Only friend invites ring loudly. Invites from non-friends or muted
groups appear quietly.

A call with a whole group doesn't ring anyone. It shows as "Alice started a
call · Join" in the group, with a notification unless the group is muted. A
call ends when the last person leaves.

The UI shows current participants, mute states, active video streams, and active
speakers. If a peer loses connectivity or media, the UI marks them as
reconnecting within seconds instead of waiting for the one-minute NGC timeout.
Video appears as soon as you join.

Audio always takes priority. On a poor link, video resolution drops first and
then fewer video streams arrive (showing avatars instead), while audio stays
clear. Each participant chooses which video streams to display in the main view
or as tiles.

## Protocol

Every message starts with `0xb0 0x01` followed by a message type byte. Inside a
room, messages travel as NGC custom packets. Because other extensions share NGC
custom packets, the first byte identifies the namespace, following the Green-Sky
scheme:

- Legacy Green-Sky one-byte packet types use 0x81 to 0xa6. Old parsers match
  those first, so new namespaces must avoid that range.
- 0x90 is the Green-Sky namespace for extensions like file sharing (FT1), which
  hs-toxsync also implements.
- 0xb0 is the TokTok namespace, with 0x01 assigned to group calls.

Packets omit a global version header. `CallState` contains the call version,
while out-of-call messages include a version field.

`Capable` lists all protocol versions a client supports. A call fixes the
protocol version at startup to the highest version supported by all initial
participants. Clients without support for that version cannot join.

After the three-byte prefix, messages are msgpack arrays, except for `Audio` and
`Video`, which use a fixed binary header (see [Media](#media)). Receivers ignore
unknown message types and trailing unknown fields. We only append new fields at
the end. This allows extending messages without bumping the protocol version;
for example, `Report` can later add arrival timestamps for delay-based
congestion control.

| Message     | Sent                                  | Contents |
| ----------- | ------------------------------------- | -------- |
| `Capable`   | lossless, to friends and in groups    | The versions of group calls I speak. |
| `Invite`    | lossless, outside the room            | See [Inviting](#inviting). |
| `Cancel`    | lossless, to whoever was invited      | The call's ID: the invite no longer stands. |
| `Decline`   | lossless, back to the inviter         | The call's ID and whether I'm busy in another call. |
| `IAm`       | lossless, to each `Capable` friend    | A hash of a room's ID and my key in it. See [Who's who](#whos-who). |
| `CallState` | lossless, to everyone in the room     | The call's ID and version, whether I'm in it, whether I send audio and video, whether I'm muted, the codecs I decode, and a revision that goes up with each change. |
| `WantVideo` | lossless, to one sender               | Whether I want your video and the largest size I'll show it at. Wanting it also asks for a key frame. |
| `KeyFrame`  | lossless, to one sender               | Send me a key frame, I lost video. |
| `Report`    | lossy, to everyone in the call, every second | Bytes of yours lost and received, and the revision of your `CallState` I have. Sent whether or not media is flowing. |
| `Audio`     | lossy, to each peer in the call       | One Opus frame. |
| `Video`     | lossy, to each peer that wants it     | One piece of a video frame. |

Ringing is outside the protocol. The client decides whether an invite or call
rings, notifies, or stays quiet.

The call ID is 64 random bits, chosen by whoever starts the call, so state from
an older call can't mix into a new one. A call room only ever has one call. In
a group's own room, two calls started at the same time become one: each person
moves to the other call if it has more people who may speak, or the same
number and a lower ID, and sends a new `CallState`. This way nobody can take
over a running call just by picking a low ID.

NGC may drop a lossless packet during reconnection. Each `Report` includes the
last received `CallState` revision for the target peer, prompting a retransmit
if outdated.

Leaving sends a `CallState` update, and leaving the room also ends participation
in the call. If a peer sends no audio and no `Report` for 5 seconds, we mark the
peer as reconnecting and pause video transmission until packets resume. Sending
`Report` every second prevents silence from looking like a disconnect.

### Media

Audio and video do not use the 80-byte RTP header from one-to-one calls. That
header is larger than an audio frame and fills a custom packet without leaving
space for our three-byte prefix. `Audio` and `Video` use a compact 12-byte
header instead:

- A number that counts up by one for each frame sent to this peer, not for
  each frame of the stream. A frame left out for one receiver is no gap for
  it, so it counts no loss and asks for no key frame: senders can choose frames
  per receiver without receivers knowing. Silence leaves no gap either.
- Capture timestamp in milliseconds. Because timestamps wrap around, receivers
  must compare differences rather than raw values.
- Numeric codec identifier. Receivers drop frames using an unknown codec.
- Two flag groups: ignorable hints such as "key frame" (or later "discardable"),
  and mandatory flags such as "encrypted". Receivers drop frames with unknown
  mandatory flags, allowing safe header extensions without a version bump.
- For video frames, fragment offset and total frame length.

The payload is the same for every receiver and kept apart from the header, so
it can be encrypted end to end later.

## Bandwidth and CPU

We run one audio encoder and one video encoder per room and send the same
payload to all requesting peers. This keeps CPU usage constant as the call
grows. We track local upload capacity separately from per-peer paths. Loss
across all paths simultaneously indicates local upload congestion rather than a
remote link issue.

Audio comes first in the upload budget:

- Audio uses a constant bit rate around 24 kbps while speaking, because variable
  bit rate leaks speech content. Under tight upload limits, the encoder steps
  down to 16 kbps or 12 kbps rarely, revealing nothing about the speech.
- Opus in-band FEC lets receivers recover a lost frame from the next frame.
- During silence, Opus DTX sends only a small packet roughly every 400 ms. A
  network observer can see speech activity but not content.
- Audio frames start at 20 ms and grow to 40 ms or 60 ms in larger calls to
  reduce packet overhead.
- Muted participants send no audio packets.

Video uses the remaining bandwidth. The encoder targets a bit rate that most
requesting peers can receive, while slower peers see an avatar instead. This
prevents a single slow link from degrading video for everyone else. The main
view has priority over tiles, and streams stay above roughly 100 kbps. We pick
the largest requested resolution from a fixed list that fits the bit rate. Rate,
resolution, and served peers change with hysteresis to avoid oscillation.

We send key frames only when asked and at most one a second however many
peers ask. Everyone shares the encoder, so each key frame costs everyone.

We use H.264 when every participant can decode H.264 and VP8 otherwise.

## Growing later

### Why calls have a size limit

An active speaker sends audio separately to every other participant. Each stream
includes the Opus payload, our header, and NGC packet overhead: roughly 40 to
70 kbps per recipient depending on frame length (we still need to measure this).
In a 16-person call, a speaker uploads to 15 peers (up to about 1 Mbps). In a
200-person call, upload would reach 8 to 14 Mbps, exceeding typical mobile data
links.

Everything else grows more slowly: silent and muted people send almost
nothing, and video degrades gently by serving fewer receivers. Audio can't: a
speaker who can't reach everyone isn't heard by some. So version 1 limits calls
to a size where an ordinary phone still reaches everyone, 16 for now, to be
checked by measuring.

### Without a new protocol

Two improvements need changes only on the sending side:

- VP8 temporal layers. A single encoder outputs layered frames so peers on slow
  links receive every second or fourth frame instead of none. Senders drop only
  discardable frames, and per-receiver sequence numbers hide the omissions.
- A second, small encoding for tiles, soon after version 1. At about 100 kbps
  per receiver a phone serves only a handful of people, so in a call of 10
  most would see pictures. A tile has a sixteenth of the pixels, so it costs
  little CPU.

### Calls of 200 and more

Larger calls require protocol version 2, which version 1 accommodates. It works
like Google Meet, except selected participants act as forwarding relays:

- Forwarders: consenting peers on fast links relay media. A speaker uploads once
  to a forwarder. Each forwarder serves a subset of the call and relays streams
  to other forwarders, keeping speaker upload constant.
- End-to-end payload encryption ensures forwarders see only headers. Senders
  encrypt with a local key distributed over NGC. We can use SFrame (RFC 9605) so
  receivers detect dropped frames via the inner counter.
- Selective forwarding sends only needed streams: audio from the loudest
  speakers (requiring an audio level in the header, because forwarders cannot
  decode) and requested video layers matching the link capacity.
- Forwarders assign per-receiver sequence numbers in the same way version 1
  senders do, so receiver code stays unchanged.

### Can NGC hold groups that large?

Every NGC member is connected to every other one, so in a group of 200 each
keeps 199 connections. Nobody has measured whether that's too costly at 200 to
500 members, especially on a phone, so the first step is to measure it in the
simulator.

If it is, the answer is groups where each member keeps a few connections that
change as people come and go, with messages passed between neighbours and
signed by their senders. c-toxcore expects everyone connected to everyone, so
this would be a new kind of group: in effect a new version of NGC, much bigger
than group calls, best designed with c-toxcore's developers. The old
conferences worked this way and were slow and fragile, so it would have to do
better.

Calls of up to 16 people don't need any of this.

## Code

hs-toxav only knows rooms as a type parameter and the room in an invite as
bytes. Creating, joining and leaving groups is up to the client, using
hs-toxcore.

- A shared stream layer. The parts of `Tox.AV.Session` that handle one
  direction of media move into their own module: assembling frames, the jitter
  buffer, the loss meter and the statistics for receiving, and numbering and
  the rate for sending. Calls with friends and group calls both use it.
- `Tox.AV.Group.Protocol` defines the message types plus `encode` and `decode`,
  with round-trip tests like `Tox.AV.MSI`.
- `Tox.AV.Group.Session` is a pure state machine like `Tox.AV.Session`. It
  tracks active calls per room, member states, speaking permissions, video
  subscriptions, bandwidth meters, served peers, and pending key frames. Sending
  operates per room, while receiving operates per room and peer. We test this
  module with simulated multi-peer runs.
- `Tox.AV.Mixer` is also pure. It mixes 10 ms frames from active peers without
  clipping and computes per-peer audio levels for speaker detection. Client echo
  cancellation must feed from this mixed output.
- `Tox.AV.Group` provides the group call handle alongside `Tox.AV` and shares
  codec instances. It exposes:
  - `RoomTransport r p` for broadcasting to a room or messaging a single peer;
  - packet inputs, room join/leave hooks, and voice-permission updates
    (including local changes);
  - `startCall`, `joinCall`, `leaveCall`, `wantVideo`, and room media senders;
  - `invite`, `cancel`, `decline`, `Capable`, and `IAm`;
  - call events: invite updates (incoming, cancelled, declined), member list and
    state changes, audio levels, video frames, stopped video, and call end.
- We need three additions in hs-toxcore: direct private-group join from invite
  details without friendship, ephemeral unsaved groups, and a reconnect event
  for known peers.

## Order of work

1. Extract the shared stream layer. One-to-one calls and existing tests remain
   unchanged.
2. Add bit-rate-based resolution scaling to one-to-one calls, because group
   video builds on this logic.
3. Finalise the protocol spec. Implement `Tox.AV.Group.Protocol` and round-trip
   tests.
4. Implement audio-only calls in regular group rooms and `Tox.AV.Mixer`.
5. Implement peer identity (`IAm`) and capability discovery (`Capable`).
6. Implement call rooms and invites using hs-toxcore direct join and unsaved
   groups. Measure join latency and audio delay over TCP relays in both the
   simulator and the real network.
7. Implement video: subscriptions, peer selection, key frames, and room codec
   negotiation.
8. Support upgrading a one-to-one call into a call room.
9. Implement client integration: rooms, invites, ringing, and UI.

## Where the spec lives

The spec lives here alongside the code while the design settles. We can move the
protocol section to the spec repository later. It specifies only wire-level
interoperability requirements, while implementation choices belong in code
comments like in hs-toxcore.

Before moving the spec, we also need to document one-to-one call wire formats
(MSI, RTP framing, and bandwidth reports). Currently, the c-toxcore codebase is
the only reference for those formats.

## Still to settle

- Confirm with Green-Sky that 0xb0 is available as the TokTok namespace.
- The field layouts, including the media header, and size limits.
- The friend packet IDs for the messages that go outside a room.
- How long "a while" is for each change in video and the list of picture
  sizes.
- The size limit, from measured costs: audio per person and what phones can
  upload.
