# The scheduler: alarms and time facts

**Status:** normative. The rules are SCHED-SET-001 to SCHED-CLOCK-002; the scenarios `features/coordinator-contract/scheduler.feature`; the messages `io/angzarr/scheduler/v1/scheduler.proto`'s.

## 1. What it is for

An alarm is a wish to be told once a time is reached. The one told is the
alarm's TARGET, a stream of any aggregate that takes alarms; an alarm's name is
unique within its target. What a passed time means is the target's to decide.

The scheduler is a package of ordinary components that an application adds if
it wants alarms. An alarm names an instant, never "after a duration", and the
fact that is delivered is `RecordAlarm`, never a payload that the asker hands
over.

## 2. The scheduler is an aggregate

It is declared like any other (`SchedulerAggregate`, its commands and its fact
marked), so a policy can list `ArmAlarm` and `CancelAlarm` in its sends, and a
handler can follow its events.

It keeps ONE stream for each target stream: the alarms of that target and
nothing else, rooted compute_root("scheduler", <the target stream's text>)
([identity-and-streams.md](identity-and-streams.md) §3.1; the stream text
of a reason key's `stream` arg, [reason-keys.md](reason-keys.md) §4). So an
alarm in trouble holds up no other target.

```text
  asked      ArmAlarm (target, alarm_id, at), CancelAlarm (target, alarm_id)
  told       RecordAlarmDue (alarm_id, armed_at_sequence): the clock's fact
  records    AlarmArmed (target, alarm_id, at), AlarmCancelled (alarm_id),
             AlarmFired (target, alarm_id, at)
  tells      RecordAlarm (alarm_id, at): the fact to the target
```

## 3. Why its own package

These are an aggregate's payloads: not core, not a component service and its
messages, not a transport. Like any aggregate's package it imports only core.

## 4. Setting and cancelling

`ArmAlarm` sets an alarm: its target is sent `RecordAlarm` once `at` is reached.
Set again before it fires, an alarm moves to the new time and the old one counts
no more (SCHED-SET-002). A time that has passed fires as soon as the scheduler
next looks (SCHED-SET-003). Set again after it fired, it fires again, also for
the same time (SCHED-SET-004).

`CancelAlarm` withdraws an alarm. One that is not set (never set, fired, or
cancelled already) is accepted and records nothing. A cancel that names no alarm
is its sender's error (SCHED-CANCEL-004).

So is an `ArmAlarm` without an instant or a name, or whose target names no
stream: a permanent failure, so nothing is set, and the event that led to it leaves
a dead letter, with an alert (C-2309).

## 5. Firing

**The list.** A projector of the scheduler's keeps the alarms that are set, in
tables of its own: `AlarmArmed` puts a row there, and `AlarmFired`,
`AlarmCancelled`, and the end or the deletion of the scheduler's stream for that
target take it away. Only the projector writes the list. The clock only reads it.
Where the scheduler's events go to a broker, an alarm that fired stays on the list until the
broker has its `AlarmFired` (BUS-DONE-001). The scheduler's own state drops the alarm by the same `AlarmFired`. The accepted
cost: while the projector is behind, the clock reports an alarm that has fired
again at each look, and nothing is recorded for it.

The clock, which takes the time from its platform alone, tells the scheduler
that an alarm is due: `RecordAlarmDue`, naming the alarm and the sequence of the
`AlarmArmed` that came due. The clock may say it twice, or after the alarm was
moved: a due that names any but the alarm's latest setting, or one that has
fired or been cancelled, is passed over. Otherwise the scheduler records
`AlarmFired`, which names the target, and a policy that follows it sends that
target `RecordAlarm`. A crash just after `AlarmFired` was recorded:

- **With a broker** the alarm is still on the list, so the clock says again that it is due. That is
  passed over, but has the unsent `AlarmFired` go out first, and the target is told (C-2467).
- **Without one**, or where the policy runs beside the scheduler's store, the
  passing on is lost, as of any event: that target is told at the next alarm that is set or
  fires for it, or at an operator's catch-up of the policy (BUS-RUN-005).

`RecordAlarm` is a fact that any aggregate may take; one that does lists it in
its declaration's `Takes` ([component-options.md](component-options.md) §7). It
is never refused. A cancel or a new time can cross it, so the target compares it
with its own state, by the time it names, and records nothing for an alarm that
it no longer waits for. A target whose aggregate does not take alarms raises an
alert, and the alarm is passed over (SCHED-FIRE-006).

## 6. RecordAlarm's identity

Its id is that of any fact a policy sends, derived from the event that caused
it, the `AlarmFired` ([identity-and-streams.md](identity-and-streams.md) §3.2).
However often the policy or the clock repeats itself, the target is given one
and the same fact (SCHED-FIRE-002).

Not an id made of the alarm's name and time: an alarm that fired and is set
again for the same time would then be taken for a repeat of the first, and its
target would never be told. Each firing is an event of its own, so it has an id
of its own.
