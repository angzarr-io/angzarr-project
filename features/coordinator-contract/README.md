# Tier: coordinator-contract

Cucumber specs for behaviour the **coordinator** (core) owns: what happens
to commands, events and snapshots after a client hands them over. Client
libraries only set proto fields that select this behaviour; they never
implement it.

## Files

| Feature | Covers |
|---|---|
| `admin.feature` | The admin surface (14.167): a distributed component registers its admin address with the admin application at its start, on a lease it renews (C-1222); the admin application learns its services by gRPC server reflection, never from a list in the registration (C-1223); an operator's call forwarded to the component it names under the admin application's identity, the operator's credential kept back, the component's answer unchanged (C-1224); angzarr does not check who asks (C-1225 is retired); a component whose lease ends dropped, a call naming it NOT_FOUND `DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED` (C-1226); a restarted admin application filled again by the renewals (C-1227); a service the component does not serve UNIMPLEMENTED `DISTRIBUTED_REASON_ADMIN_SERVICE_NOT_SERVED` (C-1228); angzarr-embedded's host replaying a handler's dead letter in process (C-1229). C-1230 and C-1231, a held registration stream's, and C-1473, a purge's reach, are retired, their ids never reused |
| `answer_declarations.feature` | What an aggregate may record and refuse (rule AGG-DECIDE-003) |
| `concurrency.feature` | A repeated message, the expected sequence and the conflict modes, and a message that another write overtakes (rules AGG-REPEAT-001 and -002, AGG-SEQ-001 and -002) |
| `component_discovery.feature` | The coordinator asks its business process to describe its one component on connect and on every reconnect; nothing is delivered before, and a waiting caller is answered UNAVAILABLE `DISTRIBUTED_REASON_COMPONENT_NOT_REGISTERED` (C-0562; 14.51); readiness; the coordinator owns every descriptor check, each a readiness key (no kind, no aggregate, no input aggregate; a policy declares no output aggregate, 14.180; no state type is not refused, 14.170; `COMPONENT_KIND_UPCASTER`, a sidecar's, as no kind; C-0687; 14.101, 14.102, 14.155); a non-SemVer rules version is accepted (C-0836; 14.104); a reconnected business process's new description replaces the one held, its new routing taken (C-1127; 14.10, 14.157) |
| `application.feature` | What an application is given (rule PLATFORM-GIVEN-001), and a target reached over a connection that the platform supplies (C-2101, C-2102); where its components run (PLATFORM-PLACE-001); that each has a coordinator of its own, and how long business logic and a coordinator elsewhere may take (PLATFORM-COORD-001; C-2306 to C-2308); its start (PLATFORM-START-001); messages handed over as objects between Rust components (PLATFORM-OBJECT-001) |
| `business_process.feature` | Business logic in another process: a call for each thing it handles, and what a call that breaks off means (rule PLATFORM-CALL-002; C-2360 to C-2364, C-2378, C-2382), and which of several open events ended the process (rule BUS-STUCK-007; C-2439 to C-2447) |
| `component_admission.feature` | How an application stops (rule PLATFORM-STOP-001) |
| `handler_sources.feature` | What each kind of handler follows, and an aggregate that joins several others (rule HANDLER-FOLLOW-001) |
| `upcasting.feature` | What an upcaster says of itself, how it is refused, and what it is asked (rule PLATFORM-UPCAST-001; what an aggregate is given: AGG-STATE-001; what a reader is given: PLATFORM-READ-001). Stored history brought up to date for a handler (C-0586); a sidecar's answers keyed by sequence, never position (C-0819, C-0821); described on connect and reconnect before it upcasts (C-1112, C-1113); while the sidecar is away only what is old waits (C-0681) |
| `per_call_delivery.feature` | What a handler is told of a delete (rule HANDLER-DELETE-001) and an end (HANDLER-END-001). C-1707 and C-1712 are retired |
| `reactor_delivery.feature` | A reactor is asked before it acts (rule HANDLER-ACT-001), and of several copies one acts (HANDLER-ACT-002). C-1410, C-1411, C-1413, C-1439, C-1441, C-1462, C-1463, C-1700, C-1711 and C-2263 are retired |
| `ingester_delivery.feature` | An ingester, an outside feed's records recorded as facts (14.173, ON HOLD, not normative: the owner answered against the draft): resuming from its own position, asked before anything is read (C-1297); a record read again recorded once, keyed by its own id (C-1298); one that cannot say where it is reading nothing, `ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED` (C-1299); a fact it got wrong holding its feed (C-1300); facts only, a command in its sends refused (C-1301) |
| `processed_state.feature` | What a delete removes and what stays (rule STORE-DELETE-001), that nobody finds it again (STORE-DELETE-002), and which build can delete (STORE-DELETE-003); what a handler is told, rule HANDLER-DELETE-001; a spent root refusing every message, rule AGG-OVER-001; a look at what a delete would take, @parked (C-1445); what is kept outside the database, held (C-2436). C-1331, C-1348, C-1442 and C-1444 are retired |
| `projector_delivery.feature` | What a projector keeps or publishes (rule HANDLER-READ-001). C-1701 to C-1705, C-2278 and C-2279 are retired |
| `query_server.feature` | A standalone query server: queries with no component behind it, no commands (UNIMPLEMENTED `DISTRIBUTED_REASON_COMMANDS_NOT_SERVED`, C-0588; 14.51), never a snapshot. @parked |
| `subscriptions.feature` | What a subscriber is sent (rule PLATFORM-LIVE-001), and a listing of one aggregate's streams (PLATFORM-READ-002); an event that cannot be upcast a book with no pages, the connection kept (C-1516); a subscriber that stops reading dropped (C-0956); what a caller may not see (C-1517, C-1086); a listing of every aggregate's streams (C-0832). C-0823, C-0827 to C-0829, C-0954 and C-1515 are retired |
| `event_receiver.feature` | One coordinator for every event handler (14.168): an event already handled (rule BUS-ORDER-002), and several copies of one handler (rule BUS-ORDER-004; C-2365 to C-2369) |
| `handler_failure.feature` | What follows when an event handler fails, or the target of a message it sent (rules BUS-STUCK-001 and -002), a command that brings its target down (C-2455), what an event needs being away, the target of its message among it (BUS-AWAY-001; C-2457 to C-2459), dead letters put back by age (BUS-STUCK-005), and a handler stopped on too many streams (BUS-STUCK-006); which failures may pass and which are permanent (PLATFORM-FAIL-001), a component's own INVALID_ARGUMENT or ABORTED (C-1170) among them. C-1157, C-1168 and C-1456 are retired |
| `handler_suspension.feature` | An operator's commands (14.163): a suspension of a root stops that stream only (C-1176), of an aggregate every stream of it (C-1177); a handler that angzarr suspended (rule MANAGE-RESUME-001); what waits and what follows a resume (rule BUS-STUCK-004); suspending by hand is @parked (C-1176 to C-1180, C-1183, C-2282); a step in flight finishes whole (C-1179); a replay gives nothing meanwhile, and never lifts it (C-1180); `ANGZARR_REASON_SUSPENSION_NOT_FOUND` and `ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD` (C-1183). C-1173 to C-1175, the resume of a halt, and C-1182, every handler with one call, are retired (14.165) |
| `readiness.feature` | What an event handler reports beside health, which it never changes: where it is suspended, and what is on the DLQ (C-1138, C-1184, C-1032, C-1904; rule MANAGE-SEE-001); looking changes nothing (C-1501; MANAGE-SEE-002); a connection that drops (rule BUS-RUN-003). C-1524, a refused credential that is not tried again, is retired: it is a row of C-1523. C-1129 to C-1136, C-1139, C-1143, C-1144 and C-1527, dead letters counted apart and streams held, are retired, as are C-1137 and C-1146, behind (14.166), and C-1147, C-1148 and C-1208, a handler run inside its caller's call (14.198) |
| `readiness_admin.feature` | ReadinessAdminService (14.162): List answers every component's readiness, paged (C-1149); Get one component's, the resource itself (C-1150); a component the runtime does not run NOT_FOUND `ANGZARR_REASON_COMPONENT_NOT_FOUND` (C-1152); a page token that does not parse (C-1529). C-1151, a watch, and C-1528, held streams listed by pages, are retired |
| `runtime_health.feature` | A runtime's liveness, readiness and overall status (14.164): alive and not ready until started (C-1185), ready once started (C-1186); a store in trouble never makes it unready (C-2294); a stuck handler never drains it (C-1195); a missing descriptor drains and never restarts (C-1197), an unreachable sidecar does neither (C-1198); a stop ends on time (rule BUS-RUN-002); what a stop or a crash cuts off waits for its stream's next event (rule BUS-RUN-005, C-1541), and, of a deleted or an ended stream, for an operator (C-1548). C-1200, a watch, C-1539, C-1542, C-1543, C-1545 and C-1546 are retired |
| `delivery_configurations.feature` | One bus feeds every event receiver, in process or over a broker (rule BUS-FEED-002), an event larger than its broker carries (rule BUS-SIZE-001; C-2370 to C-2373, C-2379), how a message becomes bytes (rule PLATFORM-FORMAT-001; C-2375 to C-2377, C-2380, C-2383 to C-2389), and components run on tasks of their own (14.198). C-1267 to C-1273, reactions run inside the caller's call, are retired (14.198) |
| `catch_up.feature` | An event receiver catches a stream up when an event of it arrives, then handles the event (rule BUS-ORDER-001), and a start searches for nothing (rule BUS-RUN-001); a handler brought up to date, when an operator asks (MANAGE-BACKFILL-001); what a handler is given, and what a broker is told (rules BUS-FEED-001, -003 and -004), how much one copy holds and how often a stopped stream is tried behind a broker (BUS-FEED-005 and -006). C-1262 to C-1264, a change feed read at a start (14.199), and C-1214, C-1219, C-2275 and C-2283, asking who is behind, are retired |
| `rules_version.feature` | What a snapshot is for, and which one is used (rule AGG-STATE-002); a query server with no registration gives no snapshot, @parked (C-0556); C-0554 and C-0555 are retired; how many are kept: `store_keeping.feature` |
| `fact_flow.feature` | What a fact is (rule AGG-DECIDE-002), what a client is told of a failure (AGG-FAIL-001), and what is kept about each message (AGG-RECORD-001 and -002), a person's end or delete included (C-2280, C-2281) |
| `state_building.feature` | What business logic decides on, and an event that stops a decision (rule AGG-STATE-001); what it is told beside its message (PLATFORM-CALL-001) |
| `ended_streams.feature` | Ended and deleted streams (rule AGG-OVER-001), and the call that deletes one (AGG-DELETE-001) |
| `temporal_query.feature` | What a reader is given of a stream (rule PLATFORM-READ-001): all of it, a part, old events in their present form, and when the result may begin with a snapshot. C-0407 is retired |
| `policy_addressing.feature` | What a handler sends and what angzarr adds (rule HANDLER-SEND-001), a wrong message or delete as the handler's error (HANDLER-SEND-002), a chain of reactions that is too long (HANDLER-SEND-003), and a delete that a handler sends (HANDLER-DELETE-002) |
| `policy_facts.feature` | When an event counts as handled (rule BUS-ORDER-003). C-1496 is retired |
| `policy_refusal.feature` | A refusal comes back to the handler that sent the command with the event that led to it (rule HANDLER-REFUSED-001), without its contents once its stream is deleted (C-2298, C-2448 to C-2450), and is not sent again once it was compensated, by another copy either (HANDLER-REFUSED-002; C-2381). C-1108 and C-1489 are retired: a handler states no expected sequence |
| `scheduler.feature` | The scheduler (rules SCHED-SET-001 to -004, SCHED-CANCEL-001, -002 and -004, SCHED-FIRE-001 to -006, SCHED-CLOCK-001 and -002) |
| `sync_modes.feature` | One RPC per mode (14.121): what the sender is told (rule AGG-DECIDE-001), and a caller that waits for handlers (BUS-CALL-001 and -002). C-0425 is retired |
| `store_keeping.feature` | What the store keeps and when a write is refused (rules STORE-KEEP-001 to -005), what a reader sees (STORE-READ-001), and which store is used (STORE-CHOICE-001) |
| `store_failure.feature` | A store that cannot be written (rule STORE-FAIL-001), and one that is damaged or lost (STORE-FAIL-002). C-1502, a test write that leaves no trace, is retired: the waiting work is tried instead |
| `store_transfer.feature` | An export, whole and of one moment, and its import into an empty store (rule STORE-MOVE-001). C-1815 is retired |
| `wire_versioning.feature` | A package per wire break, old packages frozen (14.113): a store records the package that wrote each row and the newest it has seen (C-0883, C-0884); a store of an earlier release brought up to date (rule STORE-OPEN-001, from the first release on), one that is refused, away or full (STORE-OPEN-002), and one that another release updates meanwhile (STORE-FORMAT-001). C-0885 and C-0888 to C-0891, a store that notes no format told by its shape, and C-0892 and C-0893, gates of the specification itself, are retired |
| `dead_letter_queue.feature` | What a dead letter holds, and that it leaves the DLQ once handled (rule BUS-STUCK-003): the event or the delete (C-0802), its reason a key and args, never text (C-0673; 14.37), the same one failing again (C-1155); putting dead letters back (MANAGE-REPLAY-001, C-1900, C-2310); the two measures (MANAGE-MEASURE-001, C-2250; parked); what an operator is told of an act (MANAGE-ANSWER-001). INVALID_ARGUMENT `ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID` naming the field (C-1030); the handler's store away (C-1031). C-1154 is retired: angzarr does not check who asks. C-0804, C-1097, C-1140, C-1142, C-1239, C-1500, C-1901 and C-1902 are retired: messages on the DLQ, a "processed" mark, a filter and deleting a dead letter |

## Who runs these

- **core** is the only implementer. Each scenario is a requirement on the
  coordinator; core binds them either through a coordinator cucumber runner
  or through unit tests that cite the scenario ID.
- **Client repos do not run this tier.** A client-side step definition can
  only simulate the coordinator, which tests nothing; client-rust's
  simulation worlds for `fact_flow`, `merge_strategy` (later `conflict_resolution`, now `concurrency`) and `state_building`
  are slated for removal for that reason.

## Domain vocabulary

Generic only — `order`, `inventory`, `payment`, `shipping`. No example (blackjack) types
(same rule as `../client/`, STEP_VOCABULARY.md §12, §17).

## Scenario IDs

`@C-NNNN`, shared with `../client/` and `../../parity/`; every scenario is
tagged and `just check-feature-ids` enforces presence, format and
uniqueness. Allocate the next with:

```bash
git grep -hoE '@C-[0-9]{4}' -- features parity | sort -u | tail -1
```
