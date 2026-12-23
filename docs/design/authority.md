# Authority: what is in control of what

**Status:** normative (decisions 14.179, 14.180, 14.181, 14.183, 14.184,
14.193, 14.194, 14.196 and 14.201). An index of the spec's rules, by concern,
naming who decides each; every line cites the section that holds the rule, and
none is stated here alone.

The principle, the owner's (2026-12-18): "coordinators have the final
say on routing, control, storage on everything within angzarr (not
projectors or reactors), etc. The business code is to [stay] as small and
focused as it can."

Three parties appear below. The COORDINATOR is every kind's (an
aggregate's, a policy's, a process manager's, a projector's, a
reactor's), configured by its host where a setting is
named. BUSINESS CODE is what a component's author writes and its client
library runs. A DECLARATION is the component's options and its types'
(component-options.md), copied by the generator into the descriptor the
coordinator reads (component-descriptors.md): the author writes it, the
coordinator enforces it. The ingester is on hold ([ingesters.md](ingesters.md);
decision 14.173), so nothing here says who decides what for one.

## 1. What business code decides

Only what is business:

| Who | Decides | Where |
|---|---|---|
| An aggregate | accept or refuse an input, and the events it answers; a refusal of a type its command lists | handler-contract.md §3 and §6 |
| An aggregate, a process manager | to end its own stream, by deciding `EditionEnded` as its answer's last event | edition-meta-events.md §4.1 |
| An event handler (a policy, a process manager, a reactor) | its outputs: each one's payload and its destination root, on a command the sequence it expects there where it knows one, and, under a book, each one's cause (the client library fills it under one event); for a refusal callback, its answer to the refusal | policies.md §3 and §6; process-managers.md §2; reactors.md §4 |
| An event handler | what a meta-event means to it (a projector drops its view of a purged stream; a policy tells its destination) | event-receivers.md §2.2 |
| A projector | its read model: what it folds and writes | projectors.md §1 and §3 |
| A reactor | its effect outside angzarr, its verdict, whether an effect is already applied, and its kept state's next value, which it returns with each answer | reactors.md §3; reactors.md §6 (its kept state and private caches) |

A projector and a reactor own their OUTSIDE effects, the read model and
the outside I/O. The coordinator still owns their positions, their
delivery and their dead letters (§4, §5).

## 2. Routing and addressing

A stream is named by a Cover (identity-and-streams.md §5.1).

| Concern | Who decides | Where |
|---|---|---|
| The aggregate and root a message flows to | business code, explicitly (the root; the Cover's aggregate where the type has no declaration at hand) or implicitly (the message's type) | handler-contract.md §2.1 |
| The handler, process and transport it reaches | the bus, from when it takes the message | handler-contract.md §2.1 |
| An output's aggregate | the coordinator, stamped from the payload type's declaration, replacing the Cover's; where its process has no declaration of the type (a purge request; a type of an aggregate another process holds) the Cover's aggregate, which the receiving coordinator accepts or refuses | policies.md §2; bus-interface.md §7.1 |
| An output's edition | the coordinator: the trigger's, replacing the Cover's | policies.md §2 |
| An output's root | business code; nothing fills one in (`ANGZARR_REASON_POLICY_COMMAND_NO_ROOT`) | policies.md §2 and §6 |
| A rooted type's stream | the declaration's (root) field; generated code derives the root, and the coordinator refuses any other (`ANGZARR_REASON_NOT_ITS_STREAM`) | component-options.md §15; pipeline.md §3 |
| Command or fact | the destination type's declaration, picked by generated code, never business code | policies.md §2 |
| Which types a handler may send | its declared sends, checked by the coordinator (`ANGZARR_REASON_UNDECLARED_OUTPUT`) | component-options.md §10; policies.md §2 |
| An output routed or refused | the coordinator: an aggregate it cannot route (`ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE`), a policy's output to its trigger's own stream (`ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER`), which a reactor's may name (decision 14.184) | policies.md §2; reactors.md §4 |
| A process manager's instance | the coordinator: its root the trigger's correlation, its edition the trigger's | process-managers.md §3 |

Guidance, not enforced (decision 14.180): a policy should be
single-target, with one policy per target type. A policy declares no
destination, and nothing checks how many aggregates its sends name
(policies.md, its head).

## 3. Identity

| Concern | Who decides | Where |
|---|---|---|
| command_id, fact_id | the coordinator: minted for a client's command with none, derived for a produced output and an external fact; a client may supply its own | identity-and-streams.md §3.2, §3.3, §4 and §6.1 |
| correlation_id | the coordinator when absent; a produced output takes its cause's; a client may supply its own | identity-and-streams.md §6.2 |
| causation | the coordinator stamps produced provenance and every event's EventMeta | identity-and-streams.md §6.3; handler-contract.md §7 |
| sequence | the coordinator, at the head it loaded, when the event is persisted | identity-and-streams.md §5.2; handler-contract.md §7 |
| rules version | filled by the client library from the build, stamped by the coordinator | handler-contract.md §7 |

## 4. Storage

| Concern | Who decides | Where |
|---|---|---|
| Events | the coordinator appends an answer's events, wrapped as pages, at the head it loaded | pipeline.md §4; handler-contract.md §7 |
| Snapshots | the coordinator, by the storage policy configured per aggregate or process manager, one that is due committing in the step's one write (decision 14.183); business code never decides whether or when. The declaration's `state` opts a component in. A reactor's kept state is written on every answer, with its position | snapshots.md §1, §2 and §6; handler-contract.md §7 |
| State cache | the coordinator, bounded by its host's byte budget | pipeline.md §4 |
| Positions and waiting marks | the coordinator's position store, written once a handler's outputs are taken, or after a projector's answer; a projector declaring `keeps_position` keeps its own, which the coordinator asks | event-receivers.md §1; projectors.md §7 |
| A message outbox, where the host composes one | the coordinator stores each output, addressed and stamped, in the step's one write; the bus sends and clears it | policies.md §5 |

## 5. Delivery, retries and dead-lettering

| Concern | Who decides | Where |
|---|---|---|
| Delivery | the coordinator: one delivery path for every event handler, the books it forms | event-receivers.md §2 and §2.1 |
| Retries | the bus, for as long as the handler's host lets it, by default without end; the coordinator, a lost race to the race re-run cap | command-handling.md §3; bus-interface.md §2.2; pipeline.md §4 |
| Whether outputs are sent directly or through a message outbox, and whether publishing goes through one | the host, by composition | bus-interface.md §5 and §8 |
| The failure setting (PARK, HALT) | configuration of the handler in its runtime, never a wire field | bus-interface.md §6; event-receivers.md §3 |
| Dead letters | the coordinator letters a failure and alerts, and its part ends there; an operator replays or deletes | dead-letters.md §1 and §4; dlq-admin.md §4 and §5 |
| Suspension | an operator | bus-interface.md §6.1 |

## 6. Concurrency

| Concern | Who decides | Where |
|---|---|---|
| The append | the coordinator, at the head it loaded, re-running a lost race on the new head | pipeline.md §4 |
| An expected sequence | a client, or an event handler on a command it sends, states it; the coordinator judges it under the command type's declared conflict mode, and never stamps one | pipeline.md §5; policies.md §2 |

## 7. Meta-events

| Concern | Who decides | Where |
|---|---|---|
| Recognition | the coordinator, by the type's full name | edition-meta-events.md §4.1; bus-interface.md §7.1 |
| Delivery | the coordinator hands every meta-event on the list to every event handler; the generator's default arm answers nothing | event-receivers.md §2.2 |
| A terminal meta-event in an answer | the coordinator writes `EditionEnded` in the meta_event arm, refuses one not last (`ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST`), and refuses every later input | edition-meta-events.md §4.1 |
| A purge request at its target | the target's coordinator runs it itself, never dispatching it to business code | bus-interface.md §7.1 |

## 8. Editions

| Concern | Who decides | Where |
|---|---|---|
| Forks | an operator, per stream, at a stated sequence | edition-meta-events.md §1 and §5 |
| An input to an unforked stream | the coordinator refuses it (`ANGZARR_REASON_EDITION_NOT_FORKED`) | edition-meta-events.md §2 |
| An output's edition | the coordinator: the trigger's | policies.md §2 |
| Ending an edition | an operator | edition-meta-events.md §4 and §5 |

## 9. Purge and ending

| Concern | Who decides | Where |
|---|---|---|
| A purge requested | the host's call, or an event handler's output carrying the purge meta-event | bus-interface.md §7 and §7.1 |
| A purge run | the target's coordinator, for any sender, with no check of who may: erases the stream and its unsent messages in one write, leaves its purge event, spends the root; refused in the plain build (`ANGZARR_REASON_PURGE_NOT_ENABLED`), and while an edition forked from the stream exists | bus-interface.md §7 and §7.1 |
| A spent root's inputs | the coordinator refuses every one (`ANGZARR_REASON_STREAM_PURGED`) | bus-interface.md §7 |
| Ending one stream | an operator (EndStream), or the aggregate deciding `EditionEnded`; the coordinator refuses every later input (`ANGZARR_REASON_EDITION_ENDED`) | edition-meta-events.md §4.1 and §5 |
