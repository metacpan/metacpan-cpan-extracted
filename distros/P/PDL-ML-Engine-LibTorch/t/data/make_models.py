# Regenerates the TorchScript models used by t/03-load-run.t:
#   python t/data/make_models.py
import os
import torch


class Affine(torch.nn.Module):
    """x * 2 + 1, with the 2 and the 1 held as float32 parameters"""

    def __init__(self):
        super().__init__()
        self.scale = torch.nn.Parameter(torch.tensor([2.0]))
        self.bias = torch.nn.Parameter(torch.tensor([1.0]))

    def forward(self, x):
        return x * self.scale + self.bias


class Identity(torch.nn.Module):
    def forward(self, x):
        return x


class Half(torch.nn.Module):
    def forward(self, x):
        return x.half()


class Positive(torch.nn.Module):
    def forward(self, x):
        return x > 0


here = os.path.dirname(os.path.abspath(__file__))
for m in (Affine(), Identity(), Half(), Positive()):
    name = type(m).__name__.lower() + ".pt"
    torch.jit.script(m.eval()).save(os.path.join(here, name))
