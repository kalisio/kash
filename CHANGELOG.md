# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

  - added `install_trivy` and `ensure_trivy` to install Trivy
  - added `trivy_scan_fs`, `trivy_report` and `trivy_summary` to scan a folder with Trivy, generate reports and fail on a severity threshold
  - added `trivy_scan_image` to scan a container image with Trivy
  - added `trivy_sarif_report` to convert a Trivy report to SARIF for Github code scanning
  - added `slack_trivy_report` to report a Trivy scan result (summary, links to the run and the reports, optional title) to a slack channel
  - added `templates/trivy-html.tpl`, a Trivy html report template sorted by severity that also lists secrets
  - added `install_uv` to install uv Python package manager
  - added `setup_python_env` to create a Python environment based on pyproject.toml
  - added `build_and_publish_python_lib` to build and publish a Python package
  - added `install_micromamba` to install Micromamba
  - added `setup_micromamba_env` to create Micromamba Python environment and install dependencies
  - added `run_pytest` to run lint and tests with coverage in Python Micromamba environment
  - added `run_python_lib_tests` to run tests and publish code coverage to SonarQube
  - added `publish_charts_s3` to publish several charts from a folder to s3
  - added `publish_charts_oci` to publish several charts from a folder to harbor
  - added `package_chart` to package chart Helm ( update, lint and package)
  - added `git_tag_exists` to know if a tag already exit or no
  - added `get_yaml_value` to extract values from YAML files
  - added `install_rclone` to install rclone 
  - added `get_toml_value` to extract values from TOML fields
  - support for mongo 8 (`install_mongo8`)
  - added `get_flavor_from_git_ref` `get_version_from_git_ref` `get_custom_from_git_ref` helpers to parse git ref names (tag or branch names).
  - added `install_sona_scanner_cli` to install SonarQube scanner cli tool
  - added `build_krawler_job` to adapt to monorepo

### Removed

  - support for mongo 4,5,6
  - helper to install k9s
  - support for node 16,18
  - support for Code Climate
  
### Changed

  - `sops` bumped to [3.13.3](https://github.com/getsops/sops/releases/tag/v3.13.3)
  - `age` bumped to [1.4.0](https://github.com/FiloSottile/age/releases/tag/v1.4.0)
  - `helmfile` bumped to `1.8.7`
  - `helmfile` bumped to `1.8.7`
  - `helm` bumped to `3.22.2`
  - `kubectl` bumped to `3.15.11`
  - `build_krawler_job` now names container images with k-<job> where job is extracted from package name
  - kubectl bumped to `1.28.13`
  - helm bumped to `3.14.4`
  - helmfile bumped to `0.167.1`
  - `build_docs` now takes a fourth parameter, the version of node to use to build the docs
  - `send_coverage_to_cc` now takes a second parameter, the prefix to add to files in coverage report
  - `run_kli` now uses the `--fail-on-error` kli flag
  - nvm bumped to `0.40.3`
  - node20 bumped to `20.19`
  - node22 bumped to `22.16`
  - mongodb7 bumped to `7.0.21`
  - mongodb8 bumped to `8.0.10`
  - allow `_` character in custom fields (see `get_custom_from_git_ref`)
  - run_app_tests now run lint on whole project repo (using `yarn lint`)

### Fixed

  - do our best to determine `OS_VERSION` when `VERSION_ID` is not in /etc/os-release
  - `run_app_tests` now correctly upload code coverage if asked to
