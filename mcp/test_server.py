import unittest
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

if __name__ == "__main__":
    unittest.main()
