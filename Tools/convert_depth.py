"""Convert Depth Anything V2 Small to Core ML.

    python3.12 -m venv .venv && source .venv/bin/activate
    pip install -r Tools/requirements.txt
    python Tools/convert_depth.py

The model goes into SpatialMemories/Resources, where Xcode picks it up on the next build.
Only the Small version is under Apache 2.0; Base and Large are non-commercial.
"""
import argparse
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
from transformers import AutoModelForDepthEstimation

MODEL = "depth-anything/Depth-Anything-V2-Small-hf"
SIDE = 518  # 37 patches of 14 pixels
MEAN = [0.485, 0.456, 0.406]
STD = [0.229, 0.224, 0.225]
RESOURCES = Path(__file__).resolve().parent.parent / "SpatialMemories" / "Resources"


class DepthOnly(torch.nn.Module):
    """Takes pixels in 0...1 and returns only the depth.

    Core ML's image input allows one scale for all channels, so the per-channel
    normalisation happens here, inside the model, without approximating it.
    """

    def __init__(self, model):
        super().__init__()
        self.model = model
        self.register_buffer("mean", torch.tensor(MEAN).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor(STD).view(1, 3, 1, 1))

    def forward(self, image):
        return self.model(pixel_values=(image - self.mean) / self.std).predicted_depth


def use_fixed_position_embeddings(model):
    """Skip resizing the position embeddings while tracing.

    They already fit a 518 x 518 input, so the resize changes nothing, but tracing
    records it anyway and Core ML has no bicubic upsampling.
    """
    embeddings = model.backbone.embeddings
    if embeddings.position_embeddings.shape[1] != (SIDE // 14) ** 2 + 1:
        raise SystemExit("The model's position embeddings do not match the input size.")
    embeddings.interpolate_pos_encoding = lambda tokens, height, width: embeddings.position_embeddings


def convert(model, output):
    use_fixed_position_embeddings(model)
    wrapped = DepthOnly(model).eval()
    example = torch.rand(1, 3, SIDE, SIDE)
    with torch.no_grad():
        traced = torch.jit.trace(wrapped, example)
    converted = ct.convert(
        traced,
        inputs=[ct.ImageType(name="image", shape=example.shape, scale=1 / 255,
                             color_layout=ct.colorlayout.RGB)],
        outputs=[ct.TensorType(name="depth", dtype=np.float32)],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.iOS17,
    )
    converted.author = "Depth Anything V2 (Yang et al.), converted for SpatialMemories"
    converted.license = "Apache License 2.0"
    converted.short_description = "Relative inverse depth from one photo. Larger values are nearer."
    converted.save(str(output))
    return wrapped, converted


def check(wrapped, converted):
    """Compare Core ML with PyTorch on the same picture. Core ML only runs on macOS."""
    from PIL import Image

    ramp = np.linspace(0, 255, SIDE, dtype=np.uint8)
    picture = np.stack([np.tile(ramp, (SIDE, 1)), np.tile(ramp[:, None], (1, SIDE)),
                        np.full((SIDE, SIDE), 128, np.uint8)], axis=-1)
    picture[150:350, 180:340] = (200, 60, 40)
    with torch.no_grad():
        tensor = torch.from_numpy(picture).permute(2, 0, 1)[None].float() / 255
        expected = wrapped(tensor).numpy().ravel()
    actual = converted.predict({"image": Image.fromarray(picture)})["depth"].ravel()
    correlation = np.corrcoef(expected, actual)[0, 1]
    print(f"Correlation between PyTorch and Core ML: {correlation:.5f}")
    if correlation < 0.99:
        raise SystemExit("The converted model does not match the original.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--output", type=Path, default=RESOURCES / "DepthAnythingV2Small.mlpackage")
    args = parser.parse_args()

    network = AutoModelForDepthEstimation.from_pretrained(MODEL).eval()
    module, package = convert(network, args.output)
    print(f"Saved {args.output}")
    if ct.utils._is_macos():
        check(module, package)
