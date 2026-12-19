# 1.7 framework

- [x] T001 Add the manifest, engine, required test inputs and offline regression coverage.
  files: config/release-tests.json scripts/ devcontainer.test/ qa/framework_fixture/
  verify: python3 -I -B -m unittest discover -s qa/framework_fixture
- [x] T002 Check the committed development SHA and wire branch-only offline validation.
  files: .github/workflows/ qa/framework_fixture/
  verify: python3 -B scripts/release-validation.py plan --mode release --ref release/1.7.0
