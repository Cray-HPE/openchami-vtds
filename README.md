# OpenCHAMI vTDS Integration Testing

## Overview

This repository provides for remote integration testing of the
[OpenCHAMI Release repository](https://github.com/openchami/release).
It is remotely triggered from OpenCHAMI Release from a GitHub
workflow. It runs a full OpenCHAMI deployment test using
[vTDS](https://github.com/cray-hpe/vtds-application-openchami) and a
GCP based test runner bastion, and collects test results
and logs from the test run. Data from Each test run is kept
separately in its own branch for easier access.

## Structure of the Repository

The repository is split into three general areas:

- Test results, in the `test_results` directory tree
- Infrastructure (scripts and other files needed for testing) in the `infrastructure` directory tree.
- Github actions in the `.github` directory tree

The `test_results` directory is automatically populated and should not
need to be modified by developers. The `infrastructure` and `.github`
directories contain developer modifiable code and data.

# Testing Mechanism

In the normal end-to-end flow, a workflow in the OpenCHAMI Release
repository uses application credentials provided by this repository
to run a workflow here and trigger the test run. Here is the step by
step process:

1) An event triggers the workflow on OpenCHAMI Release
1) The OpenCHAMI release workflow then triggers the `vtds.yaml` workflow here
1) The `vtds.yaml` workflow connects to the OpenCHAMI Tester bastion running in GCP via the `gcp compute ssh` command
1) On the bastion a test startup script is run that starts a test run script within a podman container
1) The test run script does the following:
   a) Clones this repository and creates a new branch based on the OpenCHAMI Release SHA and the start time of the test run
   a) Creates a new sub-directory to to contain test results in the branch
   a) Sets up and begins a monitoring loop in the background to capture results and push commits to the branch
   a) Starts deploying OpenCHAMI under vTDS on a new host cluster
   a) Periodically reports progress in the monitoring loop
   a) Collects final results and send a final commit to the branch

More information on test results can be found in the [Test Results README](test_results/README.md).

# Resources Used

The resources used by the testing mechanism include the bastion test
runner and a vTDS cluster created by the Test Runner script.

The bastion test runner itself is vTDS deployed using
- [the GCP vTDS Provider Layer](https://github.com/cray-hpe/vtds-provider-gcp)
- [the Ubuntu vTDS Platform Layer](https://github.com/cray-hpe/vtds-platform-ubuntu)
- [the Mock vTDS Cluster Layer](https://github.com/cray-hpe/vtds-cluster-mock)
- [the Test Runner vTDS Application Layer](https://github.com/cray-hpe/vtds-application-testrunner)

These layers are configured by

- [a canned provider layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/provider/gcp/provider-gcp-openchami-tester.yaml)
- [a canned platform layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/platform/ubuntu/platform-ubuntu-openchami-tester.yaml)
- [a canned mock cluster layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/cluster/mock/cluster-mock-openchami-tester.yaml)
- [a canned application layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/application/ubuntu/application-ubuntu-openchami-tester.yaml)
- a local configuration file derived from [this example](https://github.com/Cray-HPE/vtds-configs/blob/main/core-configs/vtds-openchami-test-runner.yaml)

The reason a mock cluster is used here is because no actual cluster
needs to be created for the test runner. The test runner runs natively
on a GCP instance created and populated by the platform and provider
layers. The application layer also does not do much of anything.

The vTDS Cluster used for deploying OpenCHAMI is deployed using the

- [the GCP vTDS Provider Layer](https://github.com/cray-hpe/vtds-provider-gcp)
- [the Ubuntu vTDS Platform Layer](https://github.com/cray-hpe/vtds-platform-ubuntu)
- [the KVM vTDS Cluster Layer](https://github.com/cray-hpe/vtds-cluster-kvm)
- [the OpenCHAMI vTDS Application Layer](https://github.com/cray-hpe/vtds-application-openchami)

These layers are configured by

- [a canned provider layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/provider/gcp/provider-gcp-OpenChami.yaml)
- [a canned platform layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/platform/ubuntu/platform-ubuntu-OpenChami.yaml)
- [a canned mock cluster layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/cluster/kvm/cluster-kvm-OpenChami.yaml)
- [a canned application layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/application/ubuntu/application-ubuntu-OpenChami.yaml)
- [a local configuration file](infrastructure/config.yaml) provided by this repo

The
[vTDS Core Layer repository README](https://github.com/cray-hpe/vtds-core/blob/main/README.md)
provides a good starting point for learning about vTDS. The
[vTDS OpenCHAMI Application Layer README](https://github.com/cray-hpe/vtds-application-openchami/blob/main/README.md)
provides a getting started with OpenCHAMI on vTDS guide.
