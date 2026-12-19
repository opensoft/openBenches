# Model disposable Arch worker qualification (#348)

The current one-use controller uses KVM. A second host backend must meet
the same native guest and cleanup requirements before it can be considered.

The offline model SHALL reject unsuitable hosts and incomplete case sets,
and SHALL NOT register a runner or treat a simulation as native acceptance.

Scope: one offline task set. No activation or release changes. See
openspec/changes/model-native-arch-workers/ for the decision and acceptance scenarios.
