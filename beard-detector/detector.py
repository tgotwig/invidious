"""Tells if a picture shows somebody with a beard.

One model finds the faces, a second one turns every face into 512 numbers, and `beard.json`
knows which of these numbers speak for a beard.

POST a JPEG, the answer is the probability: {"beard": 0.98}
"""

import io
import json
import signal
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import numpy as np
import onnxruntime
from PIL import Image

MAX_BYTES = 5_000_000
# Smaller faces are not counted, a beard is not visible there (share of the height of the picture)
MIN_HEIGHT = 0.08
MIN_FACE_SCORE = 0.6
# Two boxes that overlap more than this are the same face
MAX_OVERLAP = 0.3

FACE_INPUT = 640
CLIP_INPUT = 224
CLIP_MEAN = np.array([0.48145466, 0.4578275, 0.40821073], np.float32)
CLIP_STD = np.array([0.26862954, 0.26130258, 0.27577711], np.float32)


def load(model):
    options = onnxruntime.SessionOptions()
    options.intra_op_num_threads = 2
    # Give the memory back after every picture
    options.enable_cpu_mem_arena = False
    return onnxruntime.InferenceSession(HERE / model, options, providers=["CPUExecutionProvider"])


HERE = Path(__file__).parent
FACES = load("faces.onnx")
CLIP = load("clip.onnx")
BEARD = json.loads((HERE / "beard.json").read_text())
WEIGHTS = np.array(BEARD["weights"], np.float32)


def find_faces(image):
    """Returns boxes (x, y, width, height), the best ones first"""
    scale = FACE_INPUT / max(image.size)
    width, height = round(image.width * scale), round(image.height * scale)
    pixels = np.zeros((FACE_INPUT, FACE_INPUT, 3), np.float32)
    pixels[:height, :width] = np.asarray(image.resize((width, height), Image.BILINEAR))[:, :, ::-1]

    names = [output.name for output in FACES.get_outputs()]
    output = dict(zip(names, FACES.run(None, {"input": pixels.transpose(2, 0, 1)[None]})))

    # The model divides the picture into small, medium and large squares and looks for a face in each of them
    found = []
    for square in (8, 16, 32):
        scores = np.sqrt(output[f"cls_{square}"].reshape(-1).clip(0, 1) * output[f"obj_{square}"].reshape(-1).clip(0, 1))
        for index in np.flatnonzero(scores >= MIN_FACE_SCORE):
            row, column = divmod(index, FACE_INPUT // square)
            x, y, w, h = output[f"bbox_{square}"].reshape(-1, 4)[index]
            w, h = np.exp(w) * square, np.exp(h) * square
            box = ((column + x) * square - w / 2, (row + y) * square - h / 2, w, h)
            found.append((scores[index], [float(value) / scale for value in box]))

    faces = []
    for _, box in sorted(found, key=lambda face: -face[0]):
        if all(overlap(box, other) < MAX_OVERLAP for other in faces):
            faces.append(box)
    return faces


def overlap(a, b):
    width = min(a[0] + a[2], b[0] + b[2]) - max(a[0], b[0])
    height = min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1])
    if width <= 0 or height <= 0:
        return 0
    return width * height / (a[2] * a[3] + b[2] * b[3] - width * height)


def beard_probability(image, box):
    """Looks at a square around the face, with a bit more space at the chin"""
    x, y, width, height = box
    half = max(width, height) * 0.8
    center_x, center_y = x + width / 2, y + height * 0.6
    face = image.crop([round(value) for value in (center_x - half, center_y - half, center_x + half, center_y + half)])

    pixels = np.asarray(face.resize((CLIP_INPUT, CLIP_INPUT), Image.LANCZOS), np.float32) / 255
    pixels = ((pixels - CLIP_MEAN) / CLIP_STD).transpose(2, 0, 1)[None]
    numbers = CLIP.run(["image_embeds"], {"pixel_values": pixels})[0][0]
    numbers /= np.linalg.norm(numbers)
    return float(1 / (1 + np.exp(-(numbers @ WEIGHTS + BEARD["offset"]))))


def detect(data):
    image = Image.open(io.BytesIO(data), formats=["JPEG"]).convert("RGB")
    faces = [box for box in find_faces(image) if box[3] >= image.height * MIN_HEIGHT]
    return max((beard_probability(image, box) for box in faces), default=0.0)


class Handler(BaseHTTPRequestHandler):
    lock = threading.Lock()

    def do_POST(self):
        size = int(self.headers.get("Content-Length", 0))
        if size > MAX_BYTES:
            return self.answer(413, {"error": "The picture is too large."})
        data = self.rfile.read(size)
        try:
            with self.lock:
                self.answer(200, {"beard": round(detect(data), 4)})
        except (OSError, SyntaxError) as error:
            self.answer(400, {"error": f"This is not a JPEG: {error}"})

    # For the health check
    def do_GET(self):
        self.answer(200, {"status": "ok"})

    def answer(self, status, content):
        body = json.dumps(content).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit())
    ThreadingHTTPServer(("", 8000), Handler).serve_forever()
