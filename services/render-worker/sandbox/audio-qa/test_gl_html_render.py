import importlib.util
from pathlib import Path
import struct
import unittest


def load_gl_module():
    path = Path(__file__).with_name("gl-html-render.py")
    spec = importlib.util.spec_from_file_location("gl_html_render", path)
    mod = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(mod)
    return mod


class TestGlHtmlRenderUpgrades(unittest.TestCase):
    def test_parse_cli_args_supports_audio_and_audioless_modes(self):
        mod = load_gl_module()

        # Classic 3-positional form with real audio file
        a1 = mod.parse_cli_args(["scene_dir", "voice.wav", "out_dir", "--check-loop"])
        self.assertEqual(str(a1.scene), "scene_dir")
        self.assertEqual(str(a1.audio), "voice.wav")
        self.assertEqual(str(a1.out), "out_dir")
        self.assertTrue(a1.check_loop)

        # Explicit 'none' audio placeholder + duration
        a2 = mod.parse_cli_args(["scene_dir", "none", "out_dir", "--duration", "8", "--strict-loop"])
        self.assertIsNone(a2.audio)
        self.assertEqual(a2.duration, 8.0)
        self.assertTrue(a2.check_loop)
        self.assertTrue(a2.strict_loop)

        # 2-positional form without audio file
        a3 = mod.parse_cli_args(["scene_dir", "out_dir", "--duration", "6.5", "--preview", "auto"])
        self.assertIsNone(a3.audio)
        self.assertEqual(str(a3.out), "out_dir")
        self.assertEqual(a3.duration, 6.5)
        self.assertEqual(a3.preview, "auto")

    def test_extract_shader_errors_pinpoints_glsl_line_and_context(self):
        mod = load_gl_module()
        raw = "\n".join(
            [
                "THREE.WebGLProgram: Shader Error 0 - VALIDATE_STATUS false",
                "ERROR: 0:14: 'fooBar' : undeclared identifier",
                "12: vec3 a = vec3(1.0);",
                "13: float b = 0.5;",
                "> 14: float x = fooBar * b;",
                "15: gl_FragColor = vec4(a, 1.0);",
                "40: unrelated line",
            ]
        )
        out = mod.extract_shader_errors([raw])
        self.assertIn("ERROR: 0:14: 'fooBar'", out)
        self.assertIn("> 14: float x = fooBar * b;", out)
        self.assertNotIn("40: unrelated line", out)

    def test_compute_jpeg_delta_zero_for_identical_and_positive_for_diff(self):
        mod = load_gl_module()
        # Fake JPEG-prefixed buffers exercise fallback path even if PIL isn't in host python
        buf_a = b"\xff\xd8" + (b"\x10" * 512)
        buf_b = b"\xff\xd8" + (b"\xe0" * 512)
        self.assertEqual(mod.compute_jpeg_delta(buf_a, buf_a), 0.0)
        self.assertGreater(mod.compute_jpeg_delta(buf_a, buf_b), 0.5)


if __name__ == "__main__":
    unittest.main()
