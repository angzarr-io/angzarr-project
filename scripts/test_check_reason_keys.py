"""Unit tests for check_reason_keys.py (run: python3 -m unittest scripts/test_check_reason_keys.py)."""

from __future__ import annotations

import copy
import io
import json
import sys
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

import check_reason_keys as crk  # noqa: E402


# The fixture's keys beyond the checker's tables: the distributed
# transport's keys, a core key of no pinned shape, and a core key whose surface
# is readiness.
DISTRIBUTED_KEYS = (
    "DISTRIBUTED_REASON_COMPONENT_NOT_REGISTERED",
    "DISTRIBUTED_REASON_COMMANDS_NOT_SERVED",
    "DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE",
    # 14.167: the admin application's
    "DISTRIBUTED_REASON_ADMIN_TARGET_MISSING",
    "DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED",
    "DISTRIBUTED_REASON_ADMIN_SERVICE_NOT_SERVED",
    "DISTRIBUTED_REASON_ADMIN_TARGET_UNREACHABLE",
    "DISTRIBUTED_REASON_ADMIN_REGISTRATION_INVALID",
    "DISTRIBUTED_REASON_ADMIN_REFLECTION_FAILED",
)
ANGZARR_KEY = "ANGZARR_REASON_UNDECLARED_REFUSAL"
READINESS_KEY = "ANGZARR_REASON_MISSING_RULES_VERSION"

# Decision 14.157, written out apart from the checker's table so a key
# dropped from either is caught: every misconfiguration a runtime refuses
# under a spec key (the owner's ruling, 2026-12-12), each INTERNAL, with
# its args.
MISCONFIGURATIONS_14_157 = {
    "ANGZARR_REASON_UNDO_TARGETS_COMMAND": ["step", "command_type"],
    "ANGZARR_REASON_COMPONENT_NOT_DECLARED": ["component"],
    "ANGZARR_REASON_DESCRIPTOR_UNDECODABLE": ["component", "ext_err_txt"],
    "ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT": ["component", "component_kind"],
    "ANGZARR_REASON_POSITIONS_NOT_ATOMIC": ["component"],
    "ANGZARR_REASON_STORE_NO_OUTBOX": ["component"],
    "ANGZARR_REASON_AGGREGATE_NOT_REGISTERED": ["aggregate"],
    "ANGZARR_REASON_NO_EXECUTOR": [],
    "ANGZARR_REASON_CONFIG_INVALID": ["path", "cause"],
    "ANGZARR_REASON_CONFIGURED_NOT_REGISTERED": ["component", "component_kind"],
    "ANGZARR_REASON_REGISTERED_NOT_CONFIGURED": ["component", "component_kind"],
    "ANGZARR_REASON_EXPOSED_NOT_AGGREGATE": ["component", "component_kind"],
    "ANGZARR_REASON_LISTENER_NOT_LOOPBACK": ["address"],
    "ANGZARR_REASON_LISTENER_TLS_ON_UNIX_SOCKET": ["path"],
    "ANGZARR_REASON_LISTENER_TLS_INVALID": ["ext_err_txt"],
    "ANGZARR_REASON_LISTENER_AGE_GRACE_ZERO": [],
    "ANGZARR_REASON_LISTENER_SOCKET_NO_DIRECTORY": ["path"],
    "ANGZARR_REASON_BEARER_NOT_TEXT": [],
    "ANGZARR_REASON_INPUT_AGGREGATE_ABSENT": ["component", "aggregate"],
    "ANGZARR_REASON_OUTPUT_AGGREGATE_ABSENT": ["component", "aggregate"],
    "ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED": ["message", "type_name"],
    "ANGZARR_REASON_ROOT_FIELD_UNUSABLE": ["message", "field"],
    "ANGZARR_REASON_COMPONENT_NAME_INVALID": ["message", "component_name"],
    "ANGZARR_REASON_EVENT_HANDLER_NO_EVENT": ["component", "component_kind"],
    "ANGZARR_REASON_OVERRIDE_ON_OWNED_EVENT": ["event_type", "component", "aggregate"],
    "ANGZARR_REASON_EVENT_FOLDED_TWICE": ["event_type", "first", "second"],
    "ANGZARR_REASON_EVENT_SOURCE_UNKNOWN": ["component", "event_type"],
    "ANGZARR_REASON_STARTING_TYPE_NOT_HANDLED": ["component", "starting_type"],
    "ANGZARR_REASON_INPUT_FOR_PROCESS_MANAGER": ["message", "component", "input_kind"],
    "ANGZARR_REASON_COMMAND_AND_FACT": ["message"],
    "ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE": ["message", "package", "aggregate_package"],
    "ANGZARR_REASON_SENDS_NOT_INPUT": ["component", "output_type"],
    "ANGZARR_REASON_COMMUTING_NOT_OWN_EVENT": ["event_type", "other_type"],
    "ANGZARR_REASON_COMMUTING_ONE_SIDED": ["event_type", "other_type", "declaration"],
    "ANGZARR_REASON_COMMUTING_ON_PROCESS_MANAGER": ["event_type", "component"],
    "ANGZARR_REASON_GENERATED_NAME_TAKEN": ["name", "first", "second"],
    "ANGZARR_REASON_NAME_RESERVED": ["message", "name"],
    "ANGZARR_REASON_FLATTEN_FIELD_UNUSABLE": ["message", "field"],
    "ANGZARR_REASON_WELL_KNOWN_TYPE_UNMAPPED": ["message", "field", "type_name"],
    "ANGZARR_REASON_ENUM_ZERO_NOT_UNSPECIFIED": ["enum_name", "value"],
    "ANGZARR_REASON_STATE_NAME_WITHOUT_SUFFIX": ["message", "suggested_name"],
    "ANGZARR_REASON_HANDLER_KIND_MISMATCH": ["message", "input_kind", "handler_kind"],
    "EMBEDDED_REASON_LANGUAGE_NOT_LOADED": ["component", "language", "loaded"],
    "EMBEDDED_REASON_NO_LAUNCH": ["component", "language"],
    "EMBEDDED_REASON_LAUNCH_EMPTY": ["component"],
    "EMBEDDED_REASON_SOCKET_DIR_TOO_LONG": ["socket_dir", "max_bytes"],
}


def _enum(name: str, keys: list[str]) -> dict[str, Any]:
    """A key enum of `keys`, numbered densely from 1."""
    prefix = crk.PREFIXES[name]
    values = [{"name": f"{prefix}UNSPECIFIED", "number": 0}]
    values += [{"name": k, "number": n, "options": {crk.REASON_OPTION: _option(k)}} for n, k in enumerate(keys, start=1)]
    return {"name": name, "value": values}


def _option(key: str) -> dict[str, Any]:
    """A conforming (reason) option for `key`: its pinned args, else
    `stream` first for a key that concerns one stream, then `aggregate`; and
    readiness for READINESS_KEY, else its pinned status, else INTERNAL."""
    args = crk.PINNED_ARGS.get(key, (["stream"] if key in crk.STREAM_KEYS else []) + ["aggregate"])
    if key == READINESS_KEY:
        return {"args": args, crk.READINESS_SURFACE: {}}
    return {"args": args, crk.GRPC_STATUS: crk.PINNED_STATUS.get(key, "INTERNAL")}


def _good() -> dict[str, Any]:
    core = [ANGZARR_KEY] + [k for k in crk.PINNED if k.startswith("ANGZARR_REASON_")]
    core += [k for k in crk.STREAM_KEYS if k not in core] + [READINESS_KEY]
    return {
        "file": [
            {"name": "sererr/v1/sererr.proto"},
            {
                "name": crk.CORE,
                "enumType": [_enum("AngzarrReason", core)],
            },
            {"name": crk.EMBEDDED, "enumType": [_enum("EmbeddedReason", list(crk.EXACT_KEYS[(crk.EMBEDDED, "EmbeddedReason")]))]},
            {"name": crk.DISTRIBUTED, "enumType": [_enum("DistributedReason", list(DISTRIBUTED_KEYS))]},
        ]
    }


def _file(d: dict[str, Any], path: str = crk.CORE) -> dict[str, Any]:
    return next(f for f in d["file"] if f["name"] == path)


def _enum_of(d: dict[str, Any], name: str, path: str = crk.CORE) -> dict[str, Any]:
    return next(e for e in _file(d, path)["enumType"] if e["name"] == name)


def _value(d: dict[str, Any], key: str) -> dict[str, Any]:
    return next(
        v for f in d["file"] for e in f.get("enumType", []) for v in e["value"] if v["name"] == key
    )


def _catalog(d: dict[str, Any], path: str = crk.CORE) -> str:
    """A conforming catalog of `path` in `d`: one message per live key, each using its first arg."""
    lines = ["# English for the keys.", ""]
    for e in _file(d, path)["enumType"]:
        for v in e["value"][1:]:
            args = v.get("options", {}).get(crk.REASON_OPTION, {}).get("args", [])
            # A `cause` renders as its own key, so a message never names it.
            named = [a for a in args if a != "cause"]
            body = f"a {{ ${named[0]} }} failed" if named else "it failed"
            lines.append(f"{v['name']} = {body}")
    return "\n".join(lines) + "\n"


class CheckReasonKeysTest(unittest.TestCase):
    def assertProblem(self, d: dict[str, Any], fragment: str) -> None:
        problems = crk.check(d)
        self.assertTrue(any(fragment in p for p in problems), problems)

    def test_conforming_descriptor_passes(self) -> None:
        self.assertEqual(crk.check(_good()), [])

    def test_missing_file(self) -> None:
        self.assertProblem({"file": [{"name": "other.proto"}]}, "not in the descriptor set exactly once")
        for path in crk.REASON_FILES:
            with self.subTest(path=path):
                d = _good()
                d["file"].remove(_file(d, path))
                self.assertProblem(d, f"{path}: not in the descriptor set exactly once (0 found)")

    def test_an_extra_or_missing_enum(self) -> None:
        d = _good()
        _file(d)["enumType"].append({"name": "OtherReason", "value": []})
        self.assertProblem(d, "enums are")
        d = _good()
        _file(d)["enumType"].pop(0)
        self.assertProblem(d, "enums are")
        d = _good()
        _file(d, crk.EMBEDDED)["enumType"].append(_enum("DistributedReason", ["DISTRIBUTED_REASON_STRAY"]))
        self.assertProblem(d, f"{crk.EMBEDDED}: enums are")

    def test_one_enum_per_layer_and_no_status_enum(self) -> None:
        # Decision 14.104: keys by layer, one enum each; a key's status is
        # google.rpc.Code, so no file declares a status enum of its own.
        self.assertEqual(
            crk.REASON_FILES,
            {crk.CORE: ("AngzarrReason",), crk.EMBEDDED: ("EmbeddedReason",), crk.DISTRIBUTED: ("DistributedReason",)},
        )
        self.assertEqual(
            crk.PREFIXES,
            {"AngzarrReason": "ANGZARR_REASON_", "EmbeddedReason": "EMBEDDED_REASON_", "DistributedReason": "DISTRIBUTED_REASON_"},
        )
        d = _good()
        _file(d)["enumType"].append({"name": "ReasonStatus", "value": [{"name": "REASON_STATUS_UNSPECIFIED", "number": 0}]})
        self.assertProblem(d, f"{crk.CORE}: enums are")

    def test_zero_must_be_unspecified(self) -> None:
        d = _good()
        _enum_of(d, "EmbeddedReason", crk.EMBEDDED)["value"][0]["name"] = "EMBEDDED_REASON_NONE"
        self.assertProblem(d, "EmbeddedReason: 0 is 'EMBEDDED_REASON_NONE'")

    def test_numbers_are_dense(self) -> None:
        d = _good()
        _enum_of(d, "AngzarrReason")["value"].append({"name": "ANGZARR_REASON_GAP", "number": 99})
        self.assertProblem(d, "AngzarrReason: live keys are not numbered densely from 1")

    def test_an_enum_with_no_keys(self) -> None:
        d = _good()
        e = _enum_of(d, "DistributedReason", crk.DISTRIBUTED)
        e["value"] = e["value"][:1]
        self.assertProblem(d, "DistributedReason: no keys")

    def test_a_key_without_its_prefix(self) -> None:
        d = _good()
        # A role's prefix is no layer's: the router's old prefix is refused.
        e = _enum_of(d, "AngzarrReason")
        e["value"].append({"name": "ROUTER_REASON_STRAY", "number": len(e["value"])})
        self.assertProblem(d, "AngzarrReason: ROUTER_REASON_STRAY does not carry the prefix ANGZARR_REASON_")

    def test_the_prefix_alone_is_not_a_key(self) -> None:
        d = _good()
        e = _enum_of(d, "AngzarrReason")
        e["value"].append({"name": "ANGZARR_REASON_", "number": len(e["value"])})
        self.assertProblem(d, "does not carry the prefix")

    def test_a_key_not_screaming_snake(self) -> None:
        d = _good()
        e = _enum_of(d, "AngzarrReason")
        e["value"].append({"name": "ANGZARR_REASON_lower", "number": len(e["value"])})
        self.assertProblem(d, "ANGZARR_REASON_lower is not SCREAMING_SNAKE")

    def test_a_key_in_two_enums(self) -> None:
        d = _good()
        # A key with the wrong prefix lands in two enums only through a
        # second, already-reported error; the duplicate is reported too.
        e = _enum_of(d, "DistributedReason", crk.DISTRIBUTED)
        e["value"].append({"name": "ANGZARR_REASON_DUPLICATE_COMPONENT", "number": len(e["value"])})
        self.assertProblem(d, "ANGZARR_REASON_DUPLICATE_COMPONENT: a key in two enums")

    def test_exact_keys_are_exactly_these(self) -> None:
        for path, enum in crk.EXACT_KEYS:
            with self.subTest(path=path):
                d = _good()
                values = _enum_of(d, enum, path)["value"]
                values.insert(1, {"name": f"{crk.PREFIXES[enum]}EXTRA", "number": len(values)})
                self.assertProblem(d, f"{path}: {enum}: keys are")

    def test_a_key_in_two_files(self) -> None:
        # The string travels, not the package: one key in two files' enums.
        d = _good()
        values = _enum_of(d, "EmbeddedReason", crk.EMBEDDED)["value"]
        values.append({"name": "ANGZARR_REASON_UPCASTER_WITH_COMPONENT", "number": len(values)})
        self.assertProblem(d, "ANGZARR_REASON_UPCASTER_WITH_COMPONENT: a key in two enums")

    def test_every_pinned_key_is_live(self) -> None:
        for key in crk.PINNED:
            with self.subTest(key=key):
                d = _good()
                for e in (e for f in d["file"] for e in f.get("enumType", [])):
                    kept = [v for v in e["value"] if v["name"] != key]
                    if len(kept) != len(e["value"]):
                        # Keep the numbering dense: renumber what remains.
                        e["value"] = [{"name": v["name"], "number": n} for n, v in enumerate(kept)]
                problems = crk.check(d)
                self.assertIn(f"{key}: a decision pins it, and it is not a live key", problems)

    def test_decision_14_49_pins_its_keys(self) -> None:
        # The limits and conditions any coordinator may enforce: each a live
        # key. (Its fourth, the router's step limit, is retired by 14.104:
        # no step cap.)
        self.assertNotIn("ANGZARR_REASON_TOO_MANY_STEPS", crk.PINNED)
        for key in (
            "ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE",
            "ANGZARR_REASON_HANDLER_UNAVAILABLE",
        ):
            with self.subTest(key=key):
                self.assertIn(key, crk.PINNED)

    def test_decision_14_160_one_key_for_an_undecodable_payload(self) -> None:
        # The owner's ruling, 2026-12-14: a payload that does not decode is
        # one key, named for what failed, never for where the payload sat;
        # the two keys it replaces are gone, with no alias left behind.
        self.assertIn("ANGZARR_REASON_PAYLOAD_UNDECODABLE", crk.PINNED)
        for key in (
            "ANGZARR_REASON_PERSISTED_EVENT_CORRUPT",
            "ANGZARR_REASON_ANY_DECODE_FAILED",
        ):
            with self.subTest(key=key):
                self.assertNotIn(key, crk.PINNED)
                self.assertNotIn(key, crk.PINNED_STATUS)

    def test_decision_14_51_pins_its_retryable_keys(self) -> None:
        # Every retryable failure carries a key, for when the retry fails.
        for key in (
            "ANGZARR_REASON_STORE_UNAVAILABLE",
            "ANGZARR_REASON_UPCASTER_UNAVAILABLE",
            "DISTRIBUTED_REASON_COMPONENT_NOT_REGISTERED",
            "DISTRIBUTED_REASON_COMMANDS_NOT_SERVED",
            "DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE",
        ):
            with self.subTest(key=key):
                self.assertIn(key, crk.PINNED)

    def test_decision_14_62_pins_the_hosts_child_keys(self) -> None:
        # The host's own failures with a child, keyed by the spec, in the
        # local-process transport's EmbeddedReason.
        for key in (
            "EMBEDDED_REASON_CHILD_NOT_SERVING",
            "EMBEDDED_REASON_CHILD_EXIT_STATUS",
            "EMBEDDED_REASON_CHILD_NOT_EXITED",
            "EMBEDDED_REASON_PROBE_INPUT",
        ):
            with self.subTest(key=key):
                self.assertIn(key, crk.PINNED)
                self.assertIn(key, crk.EXACT_KEYS[(crk.EMBEDDED, "EmbeddedReason")])

    def test_decision_14_157_keys_every_misconfiguration(self) -> None:
        # The owner's ruling, 2026-12-12: a misconfiguration is refused
        # under a spec key, never a runtime's own code; a child's launch
        # configuration in the local-process transport's enum, pinned exactly
        # after 14.62's four, and every other in core's.
        self.assertEqual(crk.MISCONFIGURATION_KEYS, MISCONFIGURATIONS_14_157)
        embedded = [k for k in MISCONFIGURATIONS_14_157 if k.startswith("EMBEDDED_REASON_")]
        self.assertEqual(list(crk.EXACT_KEYS[(crk.EMBEDDED, "EmbeddedReason")][4:]), embedded)
        for key in MISCONFIGURATIONS_14_157:
            with self.subTest(key=key):
                self.assertIn(key, crk.PINNED)
                self.assertEqual(crk.PINNED_STATUS[key], "INTERNAL")

    def test_core_declares_angzarr_reason(self) -> None:
        self.assertEqual(crk.REASON_FILES[crk.CORE][0], "AngzarrReason")
        self.assertEqual(crk.PREFIXES["AngzarrReason"], "ANGZARR_REASON_")
        d = _good()
        _file(d)["enumType"] = [e for e in _file(d)["enumType"] if e["name"] != "AngzarrReason"]
        self.assertProblem(d, f"{crk.CORE}: enums are")
        d = _good()
        _enum_of(d, "AngzarrReason")["value"][0]["name"] = "ANGZARR_REASON_NONE"
        self.assertProblem(d, "AngzarrReason: 0 is 'ANGZARR_REASON_NONE', expected ANGZARR_REASON_UNSPECIFIED")
        self.assertIn(ANGZARR_KEY, crk.declared_args(_good(), crk.CORE))

    def test_the_good_descriptor_is_not_mutated(self) -> None:
        d = _good()
        before = copy.deepcopy(d)
        crk.check(d)
        self.assertEqual(d, before)

    def test_every_live_key_declares_its_args(self) -> None:
        d = _good()
        del _value(d, "EMBEDDED_REASON_PROBE_INPUT")["options"]
        self.assertProblem(d, "EMBEDDED_REASON_PROBE_INPUT: declares no args (its (reason) option is missing)")

    def test_an_option_without_args_declares_none(self) -> None:
        d = _good()
        _value(d, "EMBEDDED_REASON_PROBE_INPUT")["options"] = {crk.REASON_OPTION: {crk.GRPC_STATUS: "INTERNAL"}}
        self.assertEqual(crk.check(d), [])
        self.assertEqual(crk.declared_args(d)["EMBEDDED_REASON_PROBE_INPUT"], [])

    def test_declared_args_are_read_per_key(self) -> None:
        d = _good()
        _value(d, "ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE")["options"] = {crk.REASON_OPTION: {"args": ["limit"]}}
        declared = crk.declared_args(d)
        self.assertEqual(declared["ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE"], ["limit"])
        self.assertNotIn("ANGZARR_REASON_UNSPECIFIED", declared)

    def test_a_readiness_key_passes(self) -> None:
        d = _good()
        self.assertEqual(_value(d, READINESS_KEY)["options"][crk.REASON_OPTION], {"args": ["aggregate"], "readiness": {}})
        self.assertEqual(crk.check(d), [])

    def test_every_live_key_declares_one_surface(self) -> None:
        # Decision 14.65: a key's surface, its gRPC status or readiness, is
        # declared on its option; neither is a problem, and so are both.
        for key in ("EMBEDDED_REASON_PROBE_INPUT", READINESS_KEY):
            with self.subTest(key=key, surfaces="neither"):
                d = _good()
                option = _value(d, key)["options"][crk.REASON_OPTION]
                option.pop(crk.GRPC_STATUS, None)
                option.pop(crk.READINESS_SURFACE, None)
                self.assertProblem(d, f"{key}: declares no surface")
            with self.subTest(key=key, surfaces="both"):
                d = _good()
                option = _value(d, key)["options"][crk.REASON_OPTION]
                option[crk.GRPC_STATUS] = "INTERNAL"
                option[crk.READINESS_SURFACE] = {}
                self.assertProblem(d, f"{key}: declares two surfaces")

    def test_ok_is_no_status(self) -> None:
        # google.rpc.Code's zero, OK, is no key's status.
        self.assertEqual(crk.NO_STATUS, "OK")
        d = _good()
        _value(d, "EMBEDDED_REASON_PROBE_INPUT")["options"][crk.REASON_OPTION][crk.GRPC_STATUS] = "OK"
        self.assertProblem(d, "EMBEDDED_REASON_PROBE_INPUT: declares no status")

    def test_an_empty_option_declares_no_surface(self) -> None:
        d = _good()
        _value(d, "EMBEDDED_REASON_PROBE_INPUT")["options"] = {crk.REASON_OPTION: {}}
        self.assertProblem(d, "EMBEDDED_REASON_PROBE_INPUT: declares no surface")

    def test_declared_statuses_are_read_per_key(self) -> None:
        d = _good()
        _value(d, "ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE")["options"][crk.REASON_OPTION][crk.GRPC_STATUS] = "ABORTED"
        _value(d, "EMBEDDED_REASON_PROBE_INPUT")["options"] = {crk.REASON_OPTION: {}}
        statuses = crk.declared_statuses(d)
        self.assertEqual(statuses["ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE"], "ABORTED")
        self.assertEqual(statuses["EMBEDDED_REASON_CHILD_NOT_SERVING"], "INTERNAL")
        self.assertEqual(statuses[READINESS_KEY], crk.READINESS)
        self.assertEqual(statuses["EMBEDDED_REASON_PROBE_INPUT"], crk.NO_STATUS)
        self.assertNotIn("ANGZARR_REASON_UNSPECIFIED", statuses)

    def test_decision_11_names_the_keys_that_concern_one_stream(self) -> None:
        self.assertEqual(
            sorted(crk.STREAM_KEYS),
            [
                "ANGZARR_REASON_EDITION_ENDED",
                "ANGZARR_REASON_EDITION_NOT_FORKED",
                "ANGZARR_REASON_HANDLER_UNAVAILABLE",
                "ANGZARR_REASON_PM_NO_INSTANCE",
                "ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER",
                "ANGZARR_REASON_RETRY_CAP_EXHAUSTED",
                "ANGZARR_REASON_RULES_VERSION_MISMATCH",
                "ANGZARR_REASON_STATE_TYPE_MISMATCH",
                "ANGZARR_REASON_SYNC_PROJECTION_FAILED",
            ],
        )

    def test_a_key_that_concerns_one_stream_declares_stream(self) -> None:
        for key in crk.STREAM_KEYS:
            with self.subTest(key=key):
                d = _good()
                _value(d, key)["options"][crk.REASON_OPTION]["args"] = ["aggregate"]
                self.assertProblem(d, f"{key}: concerns one stream and declares no stream arg")

    def test_decision_14_65_pins_its_keys_their_statuses_and_args(self) -> None:
        pinned = {
            "ANGZARR_REASON_EDITION_NOT_FORKED": ("FAILED_PRECONDITION", ["stream", "edition"]),
            "ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER": ("INTERNAL", ["stream", "command_type"]),
            # the owner's ruling Q4, 2026-12-09
            "ANGZARR_REASON_EDITION_ENDED": ("FAILED_PRECONDITION", ["stream", "edition"]),
            # 14.156: a busy or stopped component, and a passed deadline,
            # answered alike by every runtime
            "ANGZARR_REASON_COMPONENT_BUSY": ("UNAVAILABLE", ["component"]),
            "ANGZARR_REASON_COMPONENT_STOPPED": ("UNAVAILABLE", ["component"]),
            "ANGZARR_REASON_DEADLINE_PASSED": ("DEADLINE_EXCEEDED", ["deadline"]),
            # 14.160: one key for a payload that does not decode, whatever
            # held it, DATA_LOSS for every kind
            "ANGZARR_REASON_PAYLOAD_UNDECODABLE": (
                "DATA_LOSS",
                ["kind", "type_url", "message_type", "ext_err_txt"],
            ),
            # 14.162: a replay to a component no runtime runs, recorded
            # FAILED under its own key; the readiness admin's unknown
            # component and bad page token
            "ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN": (
                "FAILED_PRECONDITION",
                ["component", "component_kind"],
            ),
            "ANGZARR_REASON_COMPONENT_NOT_FOUND": ("NOT_FOUND", ["component"]),
            "ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID": ("INVALID_ARGUMENT", []),
            # 14.163: an admin resume of a suspension not in place (its
            # stream a Cover, 14.180), and a suspension of a scope unread
            "ANGZARR_REASON_SUSPENSION_NOT_FOUND": (
                "NOT_FOUND",
                ["component", "aggregate", "stream"],
            ),
            "ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD": (
                "FAILED_PRECONDITION",
                ["component", "aggregate"],
            ),
            # 14.164: the store's failures split by recovery: lost for good
            # (a restart mends it) and damaged (an operator must act)
            "ANGZARR_REASON_STORE_LOST": ("UNAVAILABLE", ["cause"]),
            "ANGZARR_REASON_STORE_DAMAGED": ("DATA_LOSS", ["cause"]),
            # 14.166: the readiness admin's behind streams and catch-up,
            # asked of a component that receives no events, of an
            # aggregate it does not read, or malformed
            "ANGZARR_REASON_COMPONENT_NOT_EVENT_HANDLER": (
                "FAILED_PRECONDITION",
                ["component", "component_kind"],
            ),
            "ANGZARR_REASON_CATCH_UP_SCOPE_UNREAD": (
                "FAILED_PRECONDITION",
                ["component", "aggregate"],
            ),
            "ANGZARR_REASON_CATCH_UP_REQUEST_INVALID": ("INVALID_ARGUMENT", ["field"]),
            # 14.167: the suspension and republish RPCs given a malformed
            # request, or a republish of an aggregate the runtime does not
            # own; the admin application's forwarding and registration
            "ANGZARR_REASON_SUSPENSION_REQUEST_INVALID": ("INVALID_ARGUMENT", ["field"]),
            "ANGZARR_REASON_REPUBLISH_REQUEST_INVALID": ("INVALID_ARGUMENT", ["field"]),
            "ANGZARR_REASON_REPUBLISH_AGGREGATE_NOT_OWNED": ("FAILED_PRECONDITION", ["aggregate"]),
            # 14.168: a replay below the receiver's position that cannot
            # be resequenced, the replay's why
            "ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE": (
                "FAILED_PRECONDITION",
                ["component", "stream", "check"],
            ),
            # 14.172: a projector keeping its own position that does not
            # answer where it is, held, never started from 0
            "ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED": (
                "UNAVAILABLE",
                ["component", "cause"],
            ),
            # 14.172 as amended: a projector keeping its own position
            # reports a sequencing fault under the coordinator's own kinds
            "ANGZARR_REASON_POSITION_MOVED": (
                "FAILED_PRECONDITION",
                ["component", "stream", "expected", "actual"],
            ),
            "ANGZARR_REASON_POSITION_DISCONTINUOUS": (
                "FAILED_PRECONDITION",
                ["component", "stream", "expected", "found"],
            ),
            "ANGZARR_REASON_POSITION_CONFLICT": (
                "FAILED_PRECONDITION",
                ["component", "stream", "expected", "actual"],
            ),
            "DISTRIBUTED_REASON_ADMIN_TARGET_MISSING": ("INVALID_ARGUMENT", []),
            "DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED": ("NOT_FOUND", ["component"]),
            "DISTRIBUTED_REASON_ADMIN_SERVICE_NOT_SERVED": ("UNIMPLEMENTED", ["component", "service"]),
            "DISTRIBUTED_REASON_ADMIN_TARGET_UNREACHABLE": ("UNAVAILABLE", ["component"]),
            "DISTRIBUTED_REASON_ADMIN_REGISTRATION_INVALID": ("INVALID_ARGUMENT", ["field"]),
            "DISTRIBUTED_REASON_ADMIN_REFLECTION_FAILED": (
                "UNAVAILABLE",
                ["component", "admin_address"],
            ),
            # 14.157: every misconfiguration, keyed alike by every runtime
            **{key: ("INTERNAL", args) for key, args in MISCONFIGURATIONS_14_157.items()},
        }
        self.assertEqual(sorted(crk.PINNED_STATUS), sorted(pinned))
        self.assertEqual(sorted(crk.PINNED_ARGS), sorted(pinned))
        for key, (status, args) in pinned.items():
            with self.subTest(key=key):
                self.assertIn(key, crk.PINNED)
                self.assertEqual(crk.PINNED_STATUS[key], status)
                self.assertEqual(crk.PINNED_ARGS[key], args)
                d = _good()
                _value(d, key)["options"][crk.REASON_OPTION][crk.GRPC_STATUS] = "ABORTED"
                self.assertProblem(d, f"{key}: status is ABORTED, and a decision pins {status}")
                d = _good()
                option = _value(d, key)["options"][crk.REASON_OPTION]
                del option[crk.GRPC_STATUS]
                option[crk.READINESS_SURFACE] = {}
                self.assertProblem(d, f"{key}: status is {crk.READINESS}, and a decision pins {status}")
                d = _good()
                _value(d, key)["options"][crk.REASON_OPTION]["args"] = ["stream"]
                self.assertProblem(d, f"{key}: args are ['stream'], and a decision pins {args}")

    def test_decision_14_65_keys_the_hosts_misconfigurations(self) -> None:
        # One validator, the spec's keys (the owner's ruling on decision 21
        # of the 2026-10-31 run): the gaps it found are keys of their own.
        for key in (
            "ANGZARR_REASON_UPCASTER_UNKNOWN_AGGREGATE",
            "ANGZARR_REASON_UPCASTER_OTHER_AGGREGATE",
            "ANGZARR_REASON_REMOTE_SOURCE",
        ):
            with self.subTest(key=key):
                self.assertIn(key, crk.PINNED)
                self.assertIn(key, crk.declared_args(_good(), crk.CORE))

    def test_an_arg_named_twice(self) -> None:
        d = _good()
        _value(d, "ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE")["options"] = {crk.REASON_OPTION: {"args": ["limit", "limit"]}}
        self.assertProblem(d, "ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE: arg limit declared twice")

    def test_an_arg_not_snake_case(self) -> None:
        for bad in ("Limit", "cause.ext_err_txt", "step-limit", "", "_limit", "9lives", "limit_", "step__limit"):
            with self.subTest(arg=bad):
                d = _good()
                _value(d, "ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE")["options"] = {crk.REASON_OPTION: {"args": [bad]}}
                self.assertProblem(d, f"ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE: arg {bad!r} is not snake_case")

    def test_a_conforming_catalog_passes(self) -> None:
        d = _good()
        for path in crk.REASON_FILES:
            with self.subTest(path=path):
                self.assertEqual(crk.check_catalog(d, _catalog(d, path), path), [])

    def test_each_catalog_holds_only_its_files_keys(self) -> None:
        d = _good()
        text = _catalog(d, crk.EMBEDDED)
        problems = crk.check_catalog(d, text)
        self.assertIn("EMBEDDED_REASON_PROBE_INPUT: a message for no live key", problems)
        self.assertIn("ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE: no message in the catalog", problems)

    def test_a_key_with_no_message(self) -> None:
        d = _good()
        text = "\n".join(
            l for l in _catalog(d, crk.EMBEDDED).splitlines() if not l.startswith("EMBEDDED_REASON_PROBE_INPUT ")
        )
        self.assertIn(
            "EMBEDDED_REASON_PROBE_INPUT: no message in the catalog", crk.check_catalog(d, text, crk.EMBEDDED)
        )

    def test_a_message_for_no_live_key(self) -> None:
        d = _good()
        for stray in ("ANGZARR_REASON_UNSPECIFIED", "ROUTER_REASON_DUPLICATE_COMPONENT", "angzarr-embedded-stale"):
            with self.subTest(stray=stray):
                text = _catalog(d) + f"{stray} = stray\n"
                self.assertIn(f"{stray}: a message for no live key", crk.check_catalog(d, text))

    def test_a_message_twice(self) -> None:
        d = _good()
        text = _catalog(d) + "ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE = again\n"
        self.assertIn("ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE: two messages", crk.check_catalog(d, text))

    def test_a_message_naming_an_undeclared_arg(self) -> None:
        d = _good()
        text = _catalog(d) + "\n"
        text = text.replace(
            "ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE = a { $aggregate } failed",
            "ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE = stream { $stream } ran { $count ->\n    [one] a step\n   *[other] { $count } steps\n  }",
        )
        problems = crk.check_catalog(d, text)
        self.assertIn("ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE: names count, stream, which it does not declare", problems)

    def test_a_message_naming_its_cause(self) -> None:
        d = _good()
        _value(d, "ANGZARR_REASON_STORE_UNAVAILABLE")["options"] = {crk.REASON_OPTION: {"args": ["cause"]}}
        text = _catalog(d).replace(
            "ANGZARR_REASON_STORE_UNAVAILABLE = it failed",
            "ANGZARR_REASON_STORE_UNAVAILABLE = failed: { $cause }",
        )
        problems = crk.check_catalog(d, text)
        self.assertEqual(
            problems, ["ANGZARR_REASON_STORE_UNAVAILABLE: names its cause, which renders as its own key"]
        )

    def test_a_catalog_line_that_is_no_message(self) -> None:
        d = _good()
        text = _catalog(d) + "not a message\n"
        self.assertTrue(any("line" in p and "not a message" in p for p in crk.check_catalog(d, text)))

    def test_a_continuation_with_no_message_above_it(self) -> None:
        for text in ("  { $x }\n", "# a comment\n  { $x }\n", "KEY_A = a\nnot a message\n  { $x }\n"):
            with self.subTest(text=text):
                messages, problems = crk.parse_catalog(text)
                self.assertTrue(any("not a message" in p and "$x" in p for p in problems), problems)
                self.assertNotIn("x", messages.get("KEY_A", set()))

    def test_continuation_and_comment_lines(self) -> None:
        text = "# a comment\n## a group\n\nKEY_A = one { $a ->\n    [one] x\n   *[other] { $b }\n  }\nKEY_B = two\n"
        self.assertEqual(crk.parse_catalog(text), ({"KEY_A": {"a", "b"}, "KEY_B": set()}, []))

    def test_the_real_catalogs_against_the_real_protos(self) -> None:
        # The catalog shipped beside each reasons.proto conforms to the keys
        # that build into this test's descriptor shape: every message is a
        # well-formed entry, which is all this test can know without buf.
        root = Path(__file__).resolve().parent.parent / "proto"
        expect = {
            crk.CORE: ANGZARR_KEY,
            crk.EMBEDDED: "EMBEDDED_REASON_PROBE_INPUT",
            crk.DISTRIBUTED: "DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE",
        }
        for path, key in expect.items():
            with self.subTest(path=path):
                text = (root / crk.catalog_path(path)).read_text(encoding="utf-8")
                messages, problems = crk.parse_catalog(text)
                self.assertEqual(problems, [])
                self.assertIn(key, messages)
        core, _ = crk.parse_catalog((root / crk.catalog_path(crk.CORE)).read_text(encoding="utf-8"))
        transports = set(crk.EXACT_KEYS[(crk.EMBEDDED, "EmbeddedReason")]) | set(DISTRIBUTED_KEYS)
        self.assertFalse(set(core) & transports, "core's catalog holds no transport's key")

    def test_main_exit_codes(self) -> None:
        import tempfile

        bad = _good()
        _enum_of(bad, "AngzarrReason")["value"][-1]["number"] = 99
        for descriptor, catalogs, code in (
            (_good(), True, 0),
            (bad, True, 1),
            (_good(), False, 1),
        ):
            with self.subTest(code=code, catalogs=catalogs):
                out, err = io.StringIO(), io.StringIO()
                sys.stdin = io.StringIO(json.dumps(descriptor))
                with tempfile.TemporaryDirectory() as root:
                    if catalogs:
                        for path in crk.REASON_FILES:
                            target = Path(root) / crk.catalog_path(path)
                            target.parent.mkdir(parents=True, exist_ok=True)
                            target.write_text(_catalog(descriptor, path), encoding="utf-8")
                    try:
                        with redirect_stdout(out), redirect_stderr(err):
                            self.assertEqual(crk.main(["check_reason_keys.py", "-", root]), code)
                    finally:
                        sys.stdin = sys.__stdin__
                if code:
                    self.assertIn("FAIL check-reason-keys", err.getvalue())
                else:
                    self.assertIn("ok   check-reason-keys", out.getvalue())
                if not catalogs:
                    self.assertIn("reasons.en-US.ftl: no catalog", err.getvalue())
        with redirect_stderr(io.StringIO()):
            self.assertEqual(crk.main(["check_reason_keys.py"]), 2)
            self.assertEqual(crk.main(["check_reason_keys.py", "-"]), 2)


if __name__ == "__main__":
    unittest.main()
