# Signal integrity result admission

Use the existing [signal integrity contract](Sources/SignalIntegrityEngine/DESIGN.md)
and [versioned interfaces](INTERFACES.md). The public STA and TimingCore
implementations, package selectors and tracked lock remain unchanged.

| Boundary | Acceptance |
|---|---|
| Input to native SI | Resolve top, constraint targets, parasitic owners, mode, manifest identity and version. Reject drift and unsupported seeds. |
| Native execution | Retain actual deterministic settings, process observations, losses and policy identity. Preserve cancellation and reject invalid settings before publication. |
| Construction and decoding | Schema 4 completion requires matching observed modes, reduction policy, process/version and violation count. Reject missing observations and stale schemas, including after producer substitution. |
| CLI to retained evidence | Compare native numerical results and saved artifacts. Require typed failure or nonzero process exit on invalid inputs. |
| Consumer | Malformed completed SI fails before scope assessment. Native lumped results cannot confer distributed release authority. |

This changes immutable execution data and a validation predicate. Existing
cancellation and persistence transitions are preserved. A single execution
owns its working data. No shared mutable state or new concurrent protocol
is introduced. Test the completed predicate independently of file integrity
and process qualification, then exercise the public constructor, decoder,
native API and CLI and downstream review.
