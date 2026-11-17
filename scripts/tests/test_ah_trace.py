#!/usr/bin/env python3
"""Tests for scripts/ah_trace.py using recorded trace fixtures."""

import importlib.util
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FIXTURES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "trace_fixtures")

spec = importlib.util.spec_from_file_location(
    "ah_trace", os.path.join(ROOT, "ah_trace.py")
)
ah_trace = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ah_trace)


def classify_fixture(name):
    records = ah_trace.load_logs([os.path.join(FIXTURES, name)])
    return ah_trace.classify(records, initiator="iphone", holder="mac")


class TraceClassificationTests(unittest.TestCase):
    def test_disabled_iphone_stops_at_request(self):
        result = classify_fixture("iphone_disabled.txt")
        self.assertEqual(result["first_missing"], "B")
        hop_a = next(item for item in result["timeline"] if item["hop"] == "A")
        self.assertTrue(hop_a["present"])

    def test_full_chain_is_complete(self):
        result = classify_fixture("success.txt")
        self.assertIsNone(result["first_missing"])
        self.assertEqual(len(result["timeline"]), 7)
        self.assertTrue(all(item["present"] for item in result["timeline"]))
        # A broadcast ACK that another peer ignores is normal, not a misaddress.
        names = [signal["name"] for signal in result["specials"]]
        self.assertNotIn("wrong-recipient", names)

    def test_holder_defence_is_reported_as_a_special_signal(self):
        result = classify_fixture("holder_defended.txt")
        self.assertEqual(result["first_missing"], "C")
        names = [signal["name"] for signal in result["specials"]]
        self.assertIn("holder-defended", names)

    def test_missing_release_ack_is_named(self):
        result = classify_fixture("no_ack.txt")
        self.assertEqual(result["first_missing"], "B2")
        self.assertIn("RELEASE_ACK", result["action"] + result["cause"])

    def test_third_party_handoff_is_reported_as_completed_elsewhere(self):
        result = classify_fixture("other_holder.txt")
        self.assertIsNone(result["first_missing"])
        self.assertTrue(result["completed_by_other_holder"])
        self.assertEqual(result["other_holder"]["device"], "ipad")
        d_hop = next(item for item in result["timeline"] if item["hop"] == "D")
        self.assertFalse(d_hop["present"])

    def test_unattributed_log_is_low_confidence(self):
        records = [("plain.log", 1, "something happened with no device tag")]
        result = ah_trace.classify(records)
        self.assertTrue(result["low_confidence"])

    def test_buffered_holder_yield_still_completes(self):
        # The iPad yielded before the iPhone's broadcast reached the merged
        # capture, so line order alone must not hide hop C.
        records = ah_trace.load_logs(
            [os.path.join(FIXTURES, "holder_buffered.txt")]
        )
        result = ah_trace.classify(records, initiator="iphone", holder="ipad")
        self.assertIsNone(result["first_missing"])
        hop_c = next(item for item in result["timeline"] if item["hop"] == "C")
        self.assertTrue(hop_c["present"])
        self.assertEqual(hop_c["device"], "ipad")

    def test_android_tv_initiator_full_chain(self):
        records = ah_trace.load_logs(
            [os.path.join(FIXTURES, "google_tv_initiator.txt")]
        )
        result = ah_trace.classify(records, initiator="android", holder="mac")
        self.assertIsNone(result["first_missing"])
        self.assertFalse(result["low_confidence"])
        hop_a = next(item for item in result["timeline"] if item["hop"] == "A")
        self.assertEqual(hop_a["device"], "android")
        hop_c = next(item for item in result["timeline"] if item["hop"] == "C")
        self.assertEqual(hop_c["device"], "mac")

    def test_empty_input_is_rejected(self):
        code = ah_trace.main(["--log", os.path.join(FIXTURES, "does_not_exist.txt")])
        self.assertEqual(code, 2)


if __name__ == "__main__":
    unittest.main()
