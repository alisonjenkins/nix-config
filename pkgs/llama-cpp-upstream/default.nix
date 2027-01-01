{ llama-cpp }:

# nixpkgs master's llama.cpp with this repo's test skips. It used to pin
# upstream commit b7dafa0 for the `gemma-embedding2` architecture that
# llama-models.embeddinggemma-2-q8-0 needs; master's v1.1.0 already contains
# that commit, and its new build recipe (`npmRoot = "ui/lib/ui"`) no longer
# fits the old source tree, so the pin is retired. The attribute stays because
# memory-recall, scripts/retrieval-eval and CI build `.#llama-cpp-upstream`.
#
# Built without OpenBLAS. llama-server never passes its --threads to it, so each
# matrix product over 32 or more tokens could run on every core: the 4-thread
# embedding server spent about 42 s of CPU per hook run on ali-desktop instead of
# about 90 ms (2027-01-01). ggml's own kernels obey --threads, and nixpkgs builds
# them for every CPU level (GGML_CPU_ALL_VARIANTS), so AVX-512 is still used.
(llama-cpp.override { blasSupport = false; }).overrideAttrs (old: {
  # These four tests each ran into ctest's 1500 s timeout in the sandbox
  # (test-save-load-state and test-recurrent-state-rollback loop over every
  # architecture; the two "model" tests do the same with larger fixtures), so
  # the whole system build stalled for 25 min and then failed. They exercise
  # upstream test logic, not this package's wiring; the rest of the suite runs.
  # test-state-restore-fragmented needs the model test-download-model fetches
  # from huggingface.co, which the sandbox cannot resolve.
  disabledTests = (old.disabledTests or [ ]) ++ [
    "test-recurrent-state-rollback"
    "test-save-load-state"
    "test-gguf-model-data"
    "test-quant-type-selection"
    "test-state-restore-fragmented"
  ];
})
