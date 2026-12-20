import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts" / "qa"))
import catalogue_neural_dataset as neural


def row(fold=0, architecture="react", ranking="stable"):
    def source(ref, overlap, rank):
        return dict(ref=ref, revision=ref, handle=ref, path="PRIVATE_PATH",
                    start_line=1, end_line=2, kind="code",
                    forecast_features=dict(kind="code", phase="after_search",
                                           mode=ranking, overlap=overlap,
                                           query_terms=3, baseline_rank=rank,
                                           query="PRIVATE_QUERY"))
    return dict(provider="ollama", model="model", case="code",
                architecture=architecture, harness_sha="a"*40,
                harness_fingerprint="fixture", placement="before_history",
                model_digest="edition", repetition_fold=fold,
                labels={"authority": True}, context_manifests=[
                    dict(manifest=1, step=1,
                         catalogue_rows=[source(1, 3, 1), source(2, 1, 2)])],
                stages=[dict(stage="initial", events=[
                    dict(kind="jekInferenceStarted", action=1, manifest=1),
                    dict(kind="jekToolRequested", action=2, parent=1,
                         tool="read_context_fragment"),
                    dict(kind="jekToolCompleted", action=2)],
                    verified_reads=[dict(ref=2, revision=2, handle=2, path=2,
                                         action=2, tool="read_context_fragment",
                                         start_line=1, end_line=1)])])


class DatasetTests(unittest.TestCase):
    def test_exact_profiles_and_private_feature_projection(self):
        metadata = {}
        datasets = neural.datasets([row(0), row(1), row(0, "review")], metadata)
        self.assertEqual({v["architecture"] for v in metadata.values()}, {"react", "review"})
        self.assertEqual(set(metadata), set(datasets))
        self.assertEqual(len(datasets), 2)
        data = next(d for d in datasets.values() if len(d["groups"]) == 2)
        self.assertEqual(data["groups"][0], dict(fold=0, selected=1,
            candidates=[["code", "after_search", 3, 0],
                        ["code", "after_search", 1, 1]]))
        self.assertEqual(data["groups"][1]["fold"], 1)
        self.assertNotIn("PRIVATE", json.dumps(datasets))
        self.assertNotIn("fixture", json.dumps(datasets))

    def test_reject_unsupported_and_unknown_edition(self):
        denied = row()
        denied["labels"]["authority"] = False
        missing = row()
        del missing["model_digest"]
        self.assertEqual(neural.datasets([denied, missing, row(ranking="lexical")]), {})
        with self.assertRaises(ValueError):
            neural.datasets([row(fold=5)])

    def test_plan_fallback_keeps_unknown_editions_separate(self):
        a,b = row(),row()
        for x, digest in [(a, "a"*64), (b, "b"*64)]:
            del x["model_digest"]
            x["plan_sha256"] = digest
        self.assertEqual(len(neural.datasets([a,b])), 2)


if __name__ == "__main__":
    unittest.main()
