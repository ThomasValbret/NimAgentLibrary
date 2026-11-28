"""Generate CPU multilingual E5 vectors once from dump_inputs.nim output. No relevance labels are read."""
import argparse
import base64
import hashlib
import json
from pathlib import Path

import numpy as np
import onnxruntime as ort
from tokenizers import Tokenizer

parser = argparse.ArgumentParser()
parser.add_argument("model_dir", type=Path)
parser.add_argument("dump", type=Path)
parser.add_argument("output", type=Path)
args = parser.parse_args()
benchmark = json.loads(Path(__file__).with_name("questions.json").read_text())
files = {"model_quantized.onnx": "f80102d3f2a1229f387d3c81909990d8945513e347b0eab049f7de3c6f98c193",
         "tokenizer.json": "0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39"}
for name, expected in files.items():
    assert hashlib.sha256((args.model_dir / name).read_bytes()).hexdigest() == expected
tokenizer = Tokenizer.from_file(str(args.model_dir / "tokenizer.json"))
tokenizer.enable_truncation(max_length=128)
tokenizer.no_padding()
options = ort.SessionOptions()
options.intra_op_num_threads = 1
options.inter_op_num_threads = 1
model = ort.InferenceSession(str(args.model_dir / "model_quantized.onnx"), options, providers=["CPUExecutionProvider"])

def encode(text):
    encoding = tokenizer.encode(text)
    feeds = {
        "input_ids": np.array([encoding.ids], dtype=np.int64),
        "attention_mask": np.array([encoding.attention_mask], dtype=np.int64),
        "token_type_ids": np.array([encoding.type_ids], dtype=np.int64),
    }
    output = model.run(["last_hidden_state"], {n.name: feeds[n.name] for n in model.get_inputs()})[0]
    vector = output[0].mean(axis=0)
    vector /= np.linalg.norm(vector)
    return base64.b64encode(vector.astype("<f4").tobytes()).decode("ascii")

output = {"model": "Xenova/multilingual-e5-small", "revision": "761b726dd34fb83930e26aab4e9ac3899aa1fa78",
          "onnxruntime": ort.__version__, "hashes": files, "format": "base64 little-endian float32, mean pooled, L2 normalized",
          "inputs": {}}
inputs = [row["text"] for row in json.loads(args.dump.read_text())]
inputs += ["query: " + row[0] for split in ("development", "heldOut") for row in benchmark[split]]
for text in inputs:
    digest = hashlib.sha256(text.encode()).hexdigest()
    if digest not in output["inputs"]:
        output["inputs"][digest] = encode(text)
args.output.write_text(json.dumps(output, indent=2, sort_keys=True) + "\n")
