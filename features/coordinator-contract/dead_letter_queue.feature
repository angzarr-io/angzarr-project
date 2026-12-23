Feature: Dead letter queue routing
  Messages the framework cannot process and must not drop are published as
  AngzarrDeadLetter to the per-aggregate topic "angzarr.dlq.{aggregate}", where
  {aggregate} is the aggregate named by the dead letter's payload's cover. A dead letter
  is its payload and its one statement of why (decisions 14.78, 14.101 and
  14.107; docs/design/dead-letters.md):

  - the payload, one of: rejected_command (a command, a client's or one an
    event handler sent, its ids assigned), rejected_events (the events a
    policy, process manager or projector failed on), rejected_fact (a
    fact an event handler sent, given up at a time limit its host set, as
    sent), rejected_refusal (the refused command, sent
    through a message outbox, that a refusal callback failed on), or undecodable (a message outbox's entry whose bytes
    do not decode, with its origin and its producer; decision 14.160);
  - why, exactly one of: refusal (a typed refusal of a command no caller
    waited for, packed: its type is the Any's type URL, its args its
    fields), reason (every other failure: a Diagnostic, a key and its args,
    never rendered text; decision 14.37), or transport (a transport's own
    why, packed, its key implied by its type: today the distributed
    transport's PayloadRetrievalFailed, key
    DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE);
  - retry_count (the retries after the first attempt), occurred_at, and
    the producing component's name and kind (source_component,
    source_component_kind: COMPONENT_KIND_AGGREGATE, _POLICY,
    _PROCESS_MANAGER or _PROJECTOR; never _UPCASTER, whose rule bug is its
    component's, decision 14.155).

  Whether a failure was transient is read from the reason key's declared
  status, never stored. The distributed transport's DeadLetterEnvelope
  wraps the entry with the captured stack trace only (decision 14.107: no
  metadata, and a claim check's retrieval failure is the transport arm).

  Sources of dead letters, all of them work no caller waits for:
  - asynchronous commands that failed the expected-sequence check
    (ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH) or that business code
    refused with a typed refusal (the refusal arm);
  - a client's asynchronous commands at the race re-run cap
    (ANGZARR_REASON_RETRY_CAP_EXHAUSTED; decision 14.120);
  - retryable bugs a client's asynchronous command met, at the retry cap,
    under their own key as last answered;
  - an event handler's own failures, at once for a fatal bug, and at a
    time limit its host set for one that may pass; with no limit set it
    is tried for as long as it takes (decision 14.195);
  - claim-check payloads that cannot be retrieved, at the retry cap (the
    transport arm);
  - a payload that does not decode, at once and never retried, its
    handler's failure setting saying what waits
    (ANGZARR_REASON_PAYLOAD_UNDECODABLE; decisions 14.160 and 14.197), a
    message outbox's entry as the undecodable arm;
  - a command or a fact an event handler sent that nobody could take, at
    a time limit the sender's host set, and at once a command to a stream
    that is over, purged or its edition ended (decision 14.195;
    handler_failure.feature).

  A client's fact is never dead-lettered: its caller holds it (decision
  14.120; fact_flow.feature). An event handler's fact its destination rejects as
  malformed is the handler's bug: its trigger follows the handler's
  failure setting (policy_facts.feature; handler_failure.feature).

  @C-0996
  Scenario Outline: An asynchronous command whose expected sequence is not the head is dead-lettered with the mismatch key
    # Decision 14.122: staleness is a status, behind and ahead alike, never
    # a refusal; with no caller waiting it is dead-lettered.
    Given an "order" aggregate "order-1" at next_sequence 3
    When a ChangeShippingAddress command with expected sequence <expected> and correlation_id "0192f3a4-5b6c-7d8e-9f01-23456789ab07" is sent asynchronously
    Then a dead letter is published to "angzarr.dlq.order"
    And the dead letter carries the rejected command, addressed to aggregate "order" root "order-1" with correlation_id "0192f3a4-5b6c-7d8e-9f01-23456789ab07", its Handling as sent
    And the dead letter's why is the reason arm, code ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH, arg expected "<expected>" and arg actual "3"
    And the dead letter's why has no refusal arm
    And the dead letter's source_component_kind is COMPONENT_KIND_AGGREGATE

    Examples:
      | expected |
      | 1        |
      | 7        |

  @C-0738
  Scenario: A command whose business process cannot be reached is dead-lettered at the retry cap with the unavailable key
    # Decision 14.49: a retryable bug at its cap records its own key, as
    # last answered (14.48, amended), never ANGZARR_REASON_RETRY_CAP_EXHAUSTED.
    Given an "order" aggregate "order-1" at next_sequence 3
    And the retry cap is reached after 3 attempts
    And the business process handling "order" cannot be reached, its connection refused
    When an AddItem command with no expected sequence is sent asynchronously and the coordinator processes it
    Then the coordinator attempts the delivery 3 times, backing off between attempts
    And a dead letter is published to "angzarr.dlq.order"
    And the dead letter carries the rejected command
    And the dead letter's why is the reason arm, code ANGZARR_REASON_HANDLER_UNAVAILABLE, arg stream "order/order-1", arg aggregate "order" and arg cause
    And the dead letter's retry_count is 2
    And an alert is raised
    And no events are persisted

  @C-0744
  Scenario: A command whose event store keeps failing is dead-lettered at the retry cap with the store key
    # Decision 14.51: a retryable failure carries a key, so the dead letter
    # at the cap records it, as last answered, never
    # ANGZARR_REASON_RETRY_CAP_EXHAUSTED (14.48, amended).
    Given an "order" aggregate "order-1" at next_sequence 3
    And the retry cap is reached after 3 attempts
    And the "order" event store fails every write, its connection dropped
    When an AddItem command with no expected sequence is sent asynchronously and the coordinator processes it
    Then the coordinator attempts the command 3 times, backing off between attempts
    And a dead letter is published to "angzarr.dlq.order"
    And the dead letter carries the rejected command
    And the dead letter's why is the reason arm, code ANGZARR_REASON_STORE_UNAVAILABLE and arg cause
    And the dead letter's retry_count is 2
    And an alert is raised
    And no events are persisted

  @C-0444
  Scenario: A policy that keeps failing past its host's time limit is dead-lettered with the events it could not process
    # Decision 14.95: a handler's own key travels as the cause of
    # ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, under the retryable status it
    # picks (C-0678); the dead letter records it as last answered. With no
    # time limit it is tried for as long as it takes (decision 14.195).
    Given a policy "OrderFulfillment" subscribed to "order" whose handler fails UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its cause INVENTORY_UNAVAILABLE
    And the policy's host set a time limit
    When an OrderCreated event for "order-1" is delivered to the policy, and the time limit passes
    Then the policy handler was attempted more than once, backing off between attempts
    And a dead letter is published to "angzarr.dlq.order"
    And the dead letter carries the OrderCreated event as rejected_events
    And the dead letter's why is the reason arm, code ANGZARR_REASON_UNHANDLED_HANDLER_ERROR and arg cause INVENTORY_UNAVAILABLE
    And the dead letter's retry_count is the attempts after the first
    And the dead letter's source_component is "OrderFulfillment" with source_component_kind COMPONENT_KIND_POLICY

  @C-0445
  Scenario: A projector that keeps failing past its host's time limit is dead-lettered
    Given a projector "OrderSummary" subscribed to "order" whose handler fails UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its cause VIEW_STORE_UNAVAILABLE
    And the projector's host set a time limit
    When an OrderCreated event for "order-1" is delivered to the projector, and the time limit passes
    Then a dead letter is published to "angzarr.dlq.order"
    And the dead letter carries the OrderCreated event as rejected_events
    And the dead letter's source_component is "OrderSummary" with source_component_kind COMPONENT_KIND_PROJECTOR

  @C-0446
  Scenario: A fatal handler failure is dead-lettered without retries
    # Decision 14.37: a bug under INTERNAL is fatal, never retried.
    Given a policy "OrderFulfillment" subscribed to "order" whose handler fails INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its cause UNKNOWN_EVENT_VERSION
    When an OrderCreated event for "order-1" is delivered to the policy
    Then the policy handler is attempted once
    And a dead letter is published to "angzarr.dlq.order"
    And the dead letter's why is the reason arm, code ANGZARR_REASON_UNHANDLED_HANDLER_ERROR and arg cause UNKNOWN_EVENT_VERSION
    And the dead letter's retry_count is 0

  @C-0447
  Scenario: An unretrievable claim-check payload is dead-lettered at the retry cap with the transport's own why
    # Decisions 14.51 and 14.107: the retrieval failure is the dead letter's
    # why, the transport arm, a PayloadRetrievalFailed whose type implies
    # DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE; the envelope adds nothing to it.
    Given the retry cap is reached after 3 attempts
    And an OrderCreated event for "order-1" whose payload is claim-checked at "s3://payloads/abc.bin"
    And the payload store cannot return "s3://payloads/abc.bin"
    When the event is delivered to the policy "OrderFulfillment"
    Then the coordinator attempts the retrieval 3 times, backing off between attempts
    And a dead letter is published to "angzarr.dlq.order"
    And the dead letter's why is the transport arm, a PayloadRetrievalFailed whose reference has uri "s3://payloads/abc.bin" and whose failure is the payload store's code and args
    And the dead letter's why has no reason arm and no refusal arm
    And the dead letter's retry_count is 2
    And the dead letter envelope carries the dead letter and its stack trace, and nothing else
    And an alert is raised

  @C-0449
  Scenario: A dead letter is not published when processing succeeds
    Given a policy "OrderFulfillment" subscribed to "order" whose handler succeeds
    When an OrderCreated event for "order-1" is delivered to the policy
    Then no dead letter is published

  @C-0673
  Scenario: A dead letter carries a key and its args, never rendered text
    # Decision 14.37: text is rendered only where it is displayed, from a
    # catalog keyed by the code.
    Given a policy "OrderFulfillment" subscribed to "order" whose handler fails INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its cause INVENTORY_UNAVAILABLE with arg sku "sku-1", and logs "inventory service down" for itself
    When an OrderCreated event for "order-1" is delivered to the policy
    Then a dead letter is published to "angzarr.dlq.order"
    And the dead letter's why is the reason arm, code ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, arg cause INVENTORY_UNAVAILABLE and arg cause.sku "sku-1"
    And no field of the dead letter carries the text "inventory service down"

  @C-0732
  Scenario: An asynchronous command dead-lettered at the race re-run cap carries the cap key and its retry count
    # Decision 14.48: retry_count is the retries, the attempts arg less the
    # first run; the key is for write races only.
    Given an "order" aggregate "order-1" at next_sequence 3
    And the race re-run cap is 3
    And an AddItem command with no expected sequence is sent asynchronously
    And the business process answers every run with an ItemAdded event
    And another write to the "order" stream lands after each run's load and before the command is written
    When the coordinator processes the command
    Then a dead letter is published to "angzarr.dlq.order"
    And the dead letter carries the rejected command
    And the dead letter's why is the reason arm, code ANGZARR_REASON_RETRY_CAP_EXHAUSTED, arg stream "order/order-1", arg attempts "3" and arg cap "3"
    And the dead letter's retry_count is 2
    And an alert is raised

  @C-0733
  Scenario: An asynchronous command refused with a typed refusal keeps the refusal object as its why
    # Decision 14.101: the refusal arm holds the object whole, as the wire
    # carried it; its type is the Any's own type URL, its key implied.
    Given a "wallet" aggregate whose HoldFunds names the refusal InsufficientFunds, and refuses with InsufficientFunds with available 200 and requested 500 when funds are short
    When a HoldFunds command for 500 on wallet "p-1" is sent asynchronously
    Then a dead letter is published to "angzarr.dlq.wallet"
    And the dead letter carries the rejected command
    And the dead letter's why is the refusal arm, the InsufficientFunds refusal object packed, with available 200 and requested 500
    And the refusal's type URL names InsufficientFunds
    And the dead letter's why has no reason arm

  @C-1140
  Scenario: A message outbox's entry whose bytes do not decode is dead-lettered with its origin, and cleared
    # Decision 14.160: the entry has no typed book, so no cover; its origin,
    # the triggering event it was written past, locates the letter. It is
    # never sent and never retried, and the outbox keeps it no longer.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose outputs go through a message outbox, which holds a command it produced for the OrderPlaced event at sequence 3 of order "order-1"
    And the outbox entry's bytes do not decode
    When the outbox's messages are sent
    Then nothing is sent to "inventory"
    And a dead letter is published to "angzarr.dlq.order"
    And the dead letter carries the entry's bytes as undecodable, its origin order "order-1" at sequence 3 and its component "OrderToInventory"
    And the dead letter's why is the reason arm, code ANGZARR_REASON_PAYLOAD_UNDECODABLE and arg kind "command"
    And the dead letter's retry_count is 0
    And the dead letter's source_component is "OrderToInventory" with source_component_kind COMPONENT_KIND_POLICY
    And the outbox no longer holds the entry
    And an alert is raised

  @C-1141
  Scenario Outline: An event whose payload does not decode is never retried, and is dead-lettered and held under every setting
    # Decisions 14.160 and 14.197: a retry cannot make bytes decode, so it
    # is a fatal failure, and its failure setting says what waits.
    Given <handler> subscribed to "order" whose failure setting is <setting>
    When an OrderCreated event for "order-1" whose payload does not decode, in the store's own copy either, is delivered to it
    Then the handler's business code is not called
    And a dead letter is published to "angzarr.dlq.order"
    And the dead letter carries the OrderCreated event as rejected_events
    And the dead letter's why is the reason arm, code ANGZARR_REASON_PAYLOAD_UNDECODABLE and arg kind "event"
    And the dead letter's retry_count is 0
    And an alert is raised
    And the handler's position on "order-1" does not pass the OrderCreated event, and <held>

    Examples:
      | handler                         | setting | held                         |
      | a policy "OrderFulfillment"     | PARK    | the stream is parked for it  |
      | a policy "OrderFulfillment"     | HALT    | it is halted                 |
      | a projector "OrderSummary"      | PARK    | the stream is parked for it  |
      | a projector "OrderSummary"      | HALT    | it is halted                 |

  @C-1156
  Scenario: An event already dead-lettered and delivered again raises nothing, and the kept letter is unchanged
    # Decision 14.162 (A4): keep-first. An event already dead-lettered,
    # delivered again (a broker's redelivery), is not handed to its
    # receiver at all: its stream is parked, so the coordinator drops it
    # (decision 14.168), and nothing can fail again.
    Given a policy "OrderToInventory" whose failure setting is PARK
    And "OrderToInventory" failed on an event of order "0192a6b0-0000-7000-8000-000000000099", which was dead-lettered
    When that event is delivered to "OrderToInventory" again
    Then "OrderToInventory" is not handed it
    And exactly one dead letter is kept for "OrderToInventory" at that event
    And it is the letter first kept: its why, its retry count and its time unchanged
