# Ingesters: an outside feed's records, recorded as facts

**Status:** not normative yet: how an ingester hands in its records is being settled (decision 14.173); angzarr keeps its position in the feed. What stands is below: the kind, its declaration (`IngesterDecl`, `options.proto`) and its descriptor (`IngesterDescriptor`, `types.proto`). It has no service yet.

AN INGESTER IS THE INBOUND MIRROR OF A PROJECTOR. A projector folds
angzarr's events into outside output; an ingester turns an outside feed's
records into angzarr facts. It is woken by its outside feed (a topic, a
webhook's queue, a change log), never by angzarr events.

It records FACTS only, each keyed by the outside record's own id, so a
record read again is answered DUPLICATE. It sends no command: what an
outside system reports has already happened there, and a fact is the
kind that crosses a boundary and is always accepted; a command, which its
destination may refuse, would leave the ingester holding a record nobody
recorded and no business answer to give the outside system. The rules
that may refuse stay in aggregates, which a fact's own events may lead a
policy to command.

An ingester is no reactor: a reactor is woken by angzarr events and runs
an effect outside ([reactors.md](reactors.md)); an ingester is woken from
outside and runs none.

## 1. Declaration and descriptor

An ingester is declared by a marker message
([component-options.md](component-options.md) §1 and §3):

```text
message PaymentsIngester {
  option (io.angzarr.v1.component) = {
    component_name: "ingester-payments" ingester: {} };
  message Sends { RecordPaymentSettled record_payment_settled = 1; }
}
```

It follows no events, so it has no sources; a Follows in its marker
fails generation. Its sends are the facts it may record, of any
aggregate, the coordinator stamping each fact's aggregate from its type's
declaration; a command
in them fails generation. Its descriptor (IngesterDescriptor) copies its
sends ([component-descriptors.md](component-descriptors.md) §3).

Prior art: Propulsion's ingester ("gather/consume data/events from
outside the Bounded Context"), Event Modeling's translation pattern
(outside information turned into the system's own events) and DDD's
anti-corruption layer, an adapter between systems that do not share
semantics. angzarr's own "translation" is a policy's
([policies.md](policies.md)), so this kind is named for its role.
