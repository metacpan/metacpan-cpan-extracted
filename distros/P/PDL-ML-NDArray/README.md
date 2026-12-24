# PDL::ML::NDArray

Device-resident ndarray abstraction for `PDL::ML` (a Perl/PDL analog to
`torch.Tensor` / `cupy.ndarray` / `mlx.core.array`) that converts
to and from `PDL` ndarrays, with pluggable device backends (`CPU` pure-PDL
with reverse-mode autograd, `LibTorch` CUDA/MPS/ROCm slot, and extension
slots for `GGML` and `MLX`).

## Purpose & Long-Term Design

This module exists strictly to bridge two capabilities core `PDL` does not yet
provide natively:

1. **Device residency:** Keeping arrays in GPU VRAM (CUDA/MPS/ROCm/Vulkan)
   across chains of ops without copying back to host RAM on every step.
2. **Reverse-mode autograd:** A lightweight tape (`requires_grad`, `backward`,
   `grad`) so LoRA/fine-tuning loops run identically across CPU and GPU backends.

The CPU backend is intentionally wafer-thin over real `PDL`. **This module is
intended to fade away as core `PDL` gains native device-backed ndarrays and/or
autograd.**
