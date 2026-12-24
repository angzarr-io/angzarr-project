Feature: Dead letter queue routing
  Messages the framework cannot process and must not drop are published as
  AngzarrDeadLetter to the per-aggregate topic "angzarr.dlq.{aggregate}", where
  {aggregate} is the aggregate named by the dead letter's payload's cover. A dead letter
  is its payload and its one statement of why (decisions 14.78, 14.101 and
  14.107; docs/design/dead-letters.md):

  - the payload, one of: rejected_command (a command an event handler
    sent), rejected_events (the events a
    policy, process manager or projector failed on), rejected_fact (a
    fact an event handler sent, as sent), rejected_refusal (the refused command, sent
    through a message outbox, that a refusal callback failed on), or undecodable (a message outbox's entry whose bytes
    do not decode, with its origin and its producer; decision 14.160);
  - why, exactly one of: reason (a failure: a Diagnostic, a key and its args,
    never rendered text; decision 14.37), or transport (a transport's own
    why, packed, its key implied by its type; no transport has one today);
  - retry_count (the retries after the first attempt), occurred_at, and
    the producing component's name and kind (source_component,
    source_component_kind: COMPONENT_KIND_AGGREGATE, _POLICY,
    _PROCESS_MANAGER or _PROJECTOR; never _UPCASTER, whose rule bug is its
    component's, decision 14.155).

  Whether a failure was transient is read from the reason key's declared
  status, never stored. The distributed transport's DeadLetterEnvelope
  wraps the entry with the captured stack trace only (decision 14.107: no
  metadata).

  Sources of dead letters, all of them work no caller waits for:
  - an event handler's own bugs, at once;
  - a payload that does not decode, at once and never retried
    (ANGZARR_REASON_PAYLOAD_UNDECODABLE; decisions 14.160 and 14.197), a
    message outbox's entry as the undecodable arm;
  - a command or a fact an event handler sent whose target has a bug, or a
    command to a stream that is over, purged or its edition ended, at once
    (BUS-STUCK-002, BUS-ORDER-003).

  A client's command or fact is never dead-lettered: AGG-FAIL-001. An event handler's fact its destination rejects as
  malformed is the handler's bug, and its trigger waits
  (policy_facts.feature; handler_failure.feature).

  @C-0673
  Scenario: A dead letter carries a key and its args, never rendered text
    # Decision 14.37: text is rendered only where it is displayed, from a
    # catalog keyed by the code.
    Given a policy "OrderFulfillment" subscribed to "order" whose handler fails INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its cause INVENTORY_UNAVAILABLE with arg sku "sku-1", and logs "inventory service down" for itself
    When an OrderCreated event for "order-1" is delivered to the policy
    Then a dead letter is published to "angzarr.dlq.order"
    And the dead letter's why is the reason arm, code ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, arg cause INVENTORY_UNAVAILABLE and arg cause.sku "sku-1"
    And no field of the dead letter carries the text "inventory service down"

  @C-1140
  Scenario: A message outbox's entry whose bytes do not decode is dead-lettered with its origin, and held
    # Decision 14.160: the entry has no typed book to send. Its origin, the
    # triggering event it was written past, locates the letter, and its
    # target is known without its bytes. It is never sent and never retried.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose outputs go through a message outbox, which holds a command for "inventory" "inv-7" it produced for the OrderPlaced event at sequence 3 of order "order-1"
    And the outbox entry's bytes do not decode
    When the outbox's messages are sent
    Then nothing is sent to "inventory"
    And a dead letter is published to "angzarr.dlq.order"
    And the dead letter carries the entry's bytes as undecodable, its origin order "order-1" at sequence 3 and its component "OrderToInventory"
    And the dead letter's why is the reason arm, code ANGZARR_REASON_PAYLOAD_UNDECODABLE and arg kind "command"
    And the dead letter's retry_count is 0
    And the dead letter's source_component is "OrderToInventory" with source_component_kind COMPONENT_KIND_POLICY
    And a later command of "OrderToInventory" for "inventory" "inv-7" is not sent until the letter is deleted, and then is
    And an alert is raised
