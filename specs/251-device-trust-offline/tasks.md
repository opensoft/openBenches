# Device trust fixture

- [x] T001 Verify direction, owner and context boundaries, lease renewal and revocation on reopen.
  files: qa/device_fixture/
  verify: python3 -I -B -m unittest discover -s qa/device_fixture
