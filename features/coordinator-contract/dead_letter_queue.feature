Feature: Dead letter queue routing
  Messages the framework cannot process and must not drop are published as
  AngzarrDeadLetter to the per-aggregate topic "angzarr.dlq.{aggregate}", where
  {aggregate} is the aggregate named by the dead letter's payload's cover. A dead letter
  is its payload and its one statement of why (decisions 14.78, 14.101 and
  14.107; docs/design/dead-letters.md):

  - the payload, one of: rejected_command (a command an event handler
    sent), rejected_events (the events a
    policy, process manager, projector or reactor failed on, a refusal
    of a command sent for them included), or rejected_fact (a fact an event
    handler sent, as sent);
  - why, exactly one of: reason (a failure: a Diagnostic, a key and its args,
    never rendered text; decision 14.37), or transport (a transport's own
    why, packed, its key implied by its type; no transport has one today);
  - retry_count (the retries after the first attempt), occurred_at, and
    the producing component's name and kind (source_component,
    source_component_kind: COMPONENT_KIND_AGGREGATE, _POLICY,
    _PROCESS_MANAGER or _PROJECTOR; never _UPCASTER, whose failure is its
    component's, decision 14.155).

  Whether a failure was transient is read from the reason key's declared
  status, never stored. The distributed transport's DeadLetterEnvelope
  wraps the entry with the captured stack trace only (decision 14.107: no
  metadata).

  Sources of dead letters, all of them work no caller waits for:
  - a failure that can pass, once its few tries are spent;
  - an event handler's own errors, at once;
  - a payload that does not decode, at once and never retried
    (ANGZARR_REASON_PAYLOAD_UNDECODABLE; decisions 14.160 and 14.197);
  - a command or a fact an event handler sent whose target fails permanently, or a
    command to a stream that is over, deleted or ended, at once
    (BUS-STUCK-002, BUS-ORDER-003).

  A client's command or fact is never dead-lettered, but for a fact that
  needs a sensitive value of a shredded subject: AGG-FAIL-001. An event
  handler's fact its destination rejects as malformed is the handler's error
  (HANDLER-SEND-002).

  @C-0673
  Scenario: A dead letter carries a key and its args, never rendered text
    # Decision 14.37: text is rendered only where it is displayed, from a
    # catalog keyed by the code.
    Given a policy "OrderFulfillment" subscribed to "order" whose handler fails INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its cause INVENTORY_UNAVAILABLE with arg sku "sku-1", and logs "inventory service down" for itself
    When an OrderCreated event for "order-1" is delivered to the policy
    Then a dead letter is published to "angzarr.dlq.order"
    And the dead letter's why is the reason arm, code ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, arg cause INVENTORY_UNAVAILABLE and arg cause.sku "sku-1"
    And no field of the dead letter carries the text "inventory service down"
