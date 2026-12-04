import unittest
import json
import tempfile
from pathlib import Path
import server

class ProductionTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        server.ROOT = Path(self.tmp.name)
        server.MANIFEST = server.ROOT / "production.json"

    def tearDown(self):
        self.tmp.cleanup()

    def test_import_and_select(self):
        result = server.import_script("# Demo\n## Opening\nDuration: 12 seconds\nHello world\n## Closing\nGoodbye")
        self.assertEqual(result["shots"][0]["dialogue"], "Hello world")
        self.assertEqual(result["shots"][0]["notes"], "Duration: 12 seconds")
        self.assertEqual(server.load_shot(2)["dialogue"], "Goodbye")
        self.assertEqual(server.export_project()["selected"], 1)

    def test_invalid_scene(self):
        server.create_project("Demo", [{"title": "Opening"}])
        with self.assertRaises(ValueError):
            server.load_shot(0)
        self.assertEqual(server.list_shots()["selected"], 0)

    def test_take_inventory(self):
        server.create_project("Frame Demo", [{"title": "Opening"}, {"title": "Closing"}])
        folder = server.ROOT / "takes"
        folder.mkdir()
        (server.ROOT / "recording-folder.json").write_text(json.dumps({"path": str(folder)}))
        for name in ["Frame_Demo_Shot_01_Take_01.mov", "Frame_Demo_Shot_01_Take_01.bokeh.mov", "Other_Shot_02_Take_01.mov"]:
            (folder / name).write_bytes(b"test")
        takes = server.list_takes()["takes"]
        self.assertEqual(len(takes), 1)
        self.assertIn("original", takes[0])
        self.assertIn("bokeh", takes[0])
        scenes = server.production_status()["scenes"]
        self.assertTrue(scenes[0]["has_original"])
        self.assertFalse(scenes[1]["has_original"])

if __name__ == "__main__":
    unittest.main()
