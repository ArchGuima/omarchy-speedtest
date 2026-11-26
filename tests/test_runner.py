import importlib.util
import ssl
import unittest
from pathlib import Path

RUNNER_PATH = Path(__file__).resolve().parent.parent / "scripts" / "speedtest-runner.py"
spec = importlib.util.spec_from_file_location("speedtest_runner", RUNNER_PATH)
assert spec is not None and spec.loader is not None
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


class SpeedtestRunnerSecurityTests(unittest.TestCase):
    def test_tls_context_enforces_verification_and_tls12(self) -> None:
        ctx = runner.make_ssl_context()
        self.assertEqual(ctx.verify_mode, ssl.CERT_REQUIRED)
        self.assertTrue(ctx.check_hostname)
        self.assertGreaterEqual(ctx.minimum_version, ssl.TLSVersion.TLSv1_2)

    def test_clean_str_strips_markup_and_control_chars(self) -> None:
        dirty = '<img src="https://evil.example/x">Claro\x00\x07\nBSB'
        self.assertEqual(runner.clean_str(dirty, 64), 'img src="https://evil.example/x"Claro BSB')
        self.assertEqual(runner.clean_str(None, 20), "")
        self.assertEqual(len(runner.clean_str("a" * 200, 32)), 32)

    def test_parse_server_processing_ms(self) -> None:
        self.assertAlmostEqual(
            runner.parse_server_processing_ms("cfSpeedEdge;dur=3.5, cfSpeedWorker;dur=480"),
            3.5,
        )
        self.assertAlmostEqual(
            runner.parse_server_processing_ms("cfRequestDuration;dur=1.25"),
            1.25,
        )
        self.assertEqual(runner.parse_server_processing_ms(None), 0.0)
        self.assertEqual(runner.parse_server_processing_ms("cfSpeedEdge;dur=99999"), 0.0)

    def test_byte_counter_accumulates_accurately(self) -> None:
        c = runner.ByteCounter()
        c.add(1024)
        c.add(2048)
        c.add_error()
        self.assertEqual(c.snapshot(), (3072, 1))

    def test_compute_latency_and_jitter_filters_isolated_stall(self) -> None:
        lat, jit = runner.compute_latency_and_jitter([20.1, 20.5, 3100.0, 20.2, 20.8, 20.4])
        self.assertAlmostEqual(lat, 20.4, places=1)
        self.assertLess(jit, 1.5)


if __name__ == "__main__":
    unittest.main()
