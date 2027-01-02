# Native Arch worker fixtures (#348)

Run from the repository root with standard-library Python:

```sh
python3 -I -B -m unittest discover -s qa/arch_fixture
```

This is an offline contract for two **simulated** backends, not a Hyper-V
implementation or a new acceptance command. The tests read the existing
arch-native suite from the repository manifest. They do not change applicability
or its exact 1.6.2 waiver. Rehearsing a contract is not release qualification.

- A KVM fixture accepts qcow2 and a Hyper-V fixture accepts vhdx. Both model
  a stopped, unregistered Arch guest, not WSL, a container or another Linux
  distribution. The 16 GiB job and 8 GiB guest swap match the existing
  controller. Allow at least 2 GiB host reserve plus any higher station
  requirement, and space for an 80 GiB private disk.
- A generic ready flag is not enough. The simulated guest report must match
  the new reset ID, disk and both key IDs. Report configured RAM and virtual
  disk size (not free space inside the guest), active swap, the native marker,
  verified tools, private Docker state and restricted network. A mismatch
  skips every case but still enters disposal and inspection.
- The pinned source image and the prepared disk have **different** hashes.
  The latter needs a separately trusted measurement. The model never reads
  an image, signs an inventory, converts a disk or allocates real keys.
- The fake host exercises all six ordered cases twice. Check disposal
  separately from the guest cleanup case. A stale receipt, surviving key,
  registration, disk, running guest or changed golden digest is a failure.
- The KVM parity tests call the shipped controller with mocked host operations.
  The current controller intentionally retains failed disks for private
  diagnostics. That is NOT a reusable clean allocation. Quarantine and verify
  disposal before reuse; do not change retention as part of this fixture.

A real run still needs approved capacity, verified image preparation, native
marker and isolation checks, cancellation/recovery drills, and a restricted
ephemeral runner for protected evidence. See the [worker guide](../release/README.md).
