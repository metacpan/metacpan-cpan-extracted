# PDL::ML::Agent

Pure-Perl agent runtime for `PDL::ML` (`ToolRegistry` with human-in-the-loop
approval hooks, `Context` with token-budget compaction and JSONL transcript
persistence, `Loop` turn driver with guardrails, and `Trace` structured
logging), using only core `JSON::PP`.
