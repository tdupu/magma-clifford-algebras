"""Source-contract checks; a real Magma dispatch canary validates execution."""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class Gamma0Observability(unittest.TestCase):
    def test_worker_records_source_before_loading(self):
        source = (ROOT / "make/dispatch/dispatch-gamma0.mag").read_text()
        self.assertIn("PROVENANCE:", source)
        self.assertLess(source.index("PROVENANCE:"), source.index("AttachSpec"))
        for name in ("package-grpcliff.mag", "package-magma-fixes.mag",
                     "package-make.mag", "dispatch-gamma0.mag"):
            self.assertIn(name, source[source.index("PROVENANCE:"):source.index("AttachSpec")])

    def test_worker_reports_phases_without_disabling_assertions(self):
        source = (ROOT / "make/dispatch/dispatch-gamma0.mag").read_text()
        self.assertIn('SetVerbose("Clifford", 1)', source)
        self.assertNotIn("SetAssertions(0)", source)
        for stage in ("gamma0.sl2.begin", "gamma0.snfs.begin",
                      "gamma0.prerequisites.begin", "gamma0.compute.begin",
                      "gamma0.compute.end"):
            self.assertIn('DispatchStage("' + stage + '")', source)
        self.assertLess(source.index('DispatchStage("gamma0.prerequisites.begin")'),
                        source.index("Gamma0PreparePrerequisites(SL2O, alpha)"))
        self.assertLess(source.index("Gamma0PreparePrerequisites(SL2O, alpha)"),
                        source.index('DispatchStage("gamma0.compute.begin")'))

    def test_composite_brackets_the_expensive_stages(self):
        source = (ROOT / "package-grpcliff.mag").read_text()
        begin = source.index('// Case B: composite pdet')
        end = source.index('// --- End fast path ---', begin)
        branch = source[begin:end]
        for stage, operation in (("intersection", "IntersectionData(PSL2O"),
                                 ("presentation", "Presentation(sl2_loc"),
                                 ("simplify", "Simplify(H_loc)"),
                                 ("simplify_length", "SimplifyLength(sg_loc)")):
            self.assertIn("STAGE: gamma0.case_b." + stage + ".begin", branch)
            self.assertLess(branch.index("STAGE: gamma0.case_b." + stage + ".begin"),
                            branch.index(operation))


if __name__ == "__main__":
    unittest.main()
