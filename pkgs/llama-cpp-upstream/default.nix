{ llama-cpp }:

# nixpkgs master's llama.cpp with this repo's test skips. It used to pin
# upstream commit b7dafa0 for the `gemma-embedding2` architecture that
# llama-models.embeddinggemma-2-q8-0 needs; master's v1.1.0 already contains
# that commit, and its new build recipe (`npmRoot = "ui/lib/ui"`) no longer
# fits the old source tree, so the pin is retired. The attribute stays because
# memory-recall, scripts/retrieval-eval and CI build `.#llama-cpp-upstream`.
llama-cpp.overrideAttrs (old: {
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
