# OpenCHAMI vTDS Integration Testing

This repository provides for remote integration testing of the
[OpenCHAMI Release repository](https://github.com/openchami/release).
It is remotely triggered from OpenCHAMI Release from a GitHub
workflow. It runs a full OpenCHAMI deployment test using
[the vTDS OpenCHAMI Application layer](https://github.com/cray-hpe/vtds-application-openchami)
and a GCP-based test runner bastion project, and collects test results
and logs from the test run. Data from each test run is kept
separately in its own branch for easier access.

## Structure of the Repository

The repository is split into three general areas:

- Test results, in the `test_results` directory tree
- Infrastructure (scripts and other files needed for testing) in the `infrastructure` directory tree
- GitHub actions in the `.github` directory tree

The `test_results` directory is automatically populated and should not
need to be modified by developers. The `infrastructure` and `.github`
directories contain developer-modifiable code and data.

## Testing Mechanism

In the normal end-to-end flow, a workflow in the OpenCHAMI Release
repository triggers a workflow here, which runs the test deployment on
the bastion project's host. The
[infrastructure README](infrastructure/README.md) describes the step-by-step
process, and the [Test Results README](test_results/README.md)
describes how to interpret test results, including test phase status
descriptions.

## Resources Used

The resources used by the testing mechanism include the bastion project
and a vTDS cluster created by the [Test Runner script](infrastructure/run_test_deployment.sh).

### The Bastion Project

The bastion project itself is deployed by vTDS using

- [the GCP vTDS Provider Layer](https://github.com/cray-hpe/vtds-provider-gcp)
- [the Ubuntu vTDS Platform Layer](https://github.com/cray-hpe/vtds-platform-ubuntu)
- [the Mock vTDS Cluster Layer](https://github.com/cray-hpe/vtds-cluster-mock)
- [the Test Runner vTDS Application Layer](https://github.com/cray-hpe/vtds-application-testrunner)

These layers are configured by

- [a predefined Provider layer 'organization' configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/provider/gcp/provider-gcp-hpe-org.yaml) that provides organization-specific data
- [a predefined Provider layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/provider/gcp/provider-gcp-openchami-tester.yaml)
- [a predefined Platform layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/platform/ubuntu/platform-ubuntu-openchami-tester.yaml)
- [a predefined mock Cluster layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/cluster/mock/cluster-mock-openchami-tester.yaml)
- [a predefined Application layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/application/ubuntu/application-ubuntu-openchami-tester.yaml)
- a core configuration file derived from [this example](https://github.com/Cray-HPE/vtds-configs/blob/main/core-configs/vtds-openchami-test-runner.yaml) that pulls together all of those resources and provides a small amount of site-specific configuration on top of that

A mock cluster is used here because no actual cluster needs to be
created for the test runner. The test runner runs natively
on a GCP instance created and populated by the Platform and Provider
layers. The Application layer has minimal functional content, so no
meaningful config to update.

### The vTDS Deployment Test Cluster

The vTDS Cluster used for deploying OpenCHAMI is deployed using

- [the GCP vTDS Provider Layer](https://github.com/cray-hpe/vtds-provider-gcp)
- [the Ubuntu vTDS Platform Layer](https://github.com/cray-hpe/vtds-platform-ubuntu)
- [the KVM vTDS Cluster Layer](https://github.com/cray-hpe/vtds-cluster-kvm)
- [the OpenCHAMI vTDS Application Layer](https://github.com/cray-hpe/vtds-application-openchami)

These layers are configured by

- [a predefined Provider layer 'organization' configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/provider/gcp/provider-gcp-hpe-org.yaml) that provides organization-specific data
- [a predefined Provider layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/provider/gcp/provider-gcp-openChami.yaml)
- [a predefined Platform layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/platform/ubuntu/platform-ubuntu-openChami.yaml)
- [a predefined KVM Cluster layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/cluster/kvm/cluster-kvm-openChami.yaml)
- [a predefined Application layer configuration overlay](https://github.com/Cray-HPE/vtds-configs/blob/main/layers/application/ubuntu/application-ubuntu-openChami.yaml)
- [a templated core configuration file](infrastructure/config.yaml) provided by this repo that pulls together all of those resources and provides a small amount of OpenCHAMI Test Platform-specific config on top of that

## Deploying the Infrastructure in a New GCP Organization

To deploy this infrastructure in a new GCP organization, do the following:

- Compose a new Provider layer 'organization' configuration for the new organization
- Compose a new bastion project core configuration that references the new Provider layer 'organization' configuration
- Deploy the bastion project from the new configuration
- Log in to the bastion project's host as `testbuilder` and copy the [start_test.sh script](infrastructure/start_test.sh) to that user's home directory
- Create an SSH user credential for `testbuilder` that will be used to access and update this repo from the host, and add this key pair to the bastion project as a Google secret named `github-deploy-key`
- Create a GCP service account with permission to SSH to the bastion project's host over IAP
- Fork or update this repository to
  - adjust the [core configuration](infrastructure/config.yaml) to pull in the new Provider layer 'organization' configuration
  - create a GitHub secret containing Google Creds for the new GCP service account for the workflows to find in `GOOGLE_CREDS`
  - add the `testbuilder` user credential's public key to GitHub and authorize it as a contributor to this project
  - if you forked
    - create a new GitHub application credential to be used for [triggering the `vtds.yml` workflow](infrastructure/README.md)
    - apply that credential as a secret to the remote repo that owns the triggering workflow as appropriate to the triggering workflow
    - update the project-id and `--project` option to `gcloud compute ssh` in vtds.yml to match your bastion project
    - if necessary, update the zone and instance name (the instance name will remain the same unless you changed it in the project configuration) in the vtds.yml workflow

## More About vTDS

The
[vTDS Core Layer repository README](https://github.com/cray-hpe/vtds-core/blob/main/README.md)
provides a good starting point for learning about vTDS. The
[vTDS OpenCHAMI Application Layer README](https://github.com/cray-hpe/vtds-application-openchami/blob/main/README.md)
provides a guide to getting started with OpenCHAMI on vTDS.
