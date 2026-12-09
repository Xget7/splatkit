import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    "clang_tidy_cached", Path(__file__).resolve().parents[1] / "clang_tidy_cached.py")
cached = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cached)


class ClangTidyCachedTest(unittest.TestCase):
    def test_preprocess_command_drops_outputs_and_dependency_files(self):
        command = ["clang++", "-Iinclude", "-MD", "-MT", "a.o", "-MF", "a.d",
                   "-o", "a.o", "-c", "a.cpp"]
        self.assertEqual(cached.preprocess_command(command),
                         ["clang++", "-Iinclude", "a.cpp", "-E", "-dD"])

    def test_included_files_reads_line_markers(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            (root / "a.cpp").write_text("")
            (root / 'we"ird.h').write_text("")
            preprocessed = (b'# 1 "a.cpp"\n# 1 "<built-in>" 1\n'
                            b'# 1 "./we\\"ird.h" 1\nint x;\n# 2 "a.cpp" 2\n')
            self.assertEqual(cached.included_files(preprocessed, str(root)),
                             [str(root / "a.cpp"), str(root / 'we"ird.h')])


if __name__ == "__main__":
    unittest.main()
