# Greenbone Community Edition – Manual Feed Update & Validation

A Bash utility to simplify Greenbone Community Edition feed updates, perform operational checks, and validate feed availability using Docker Compose.

The script automates the manual feed update and verification process, helping administrators identify potential problems without having to run multiple commands individually.

---

## Table of Contents

- [Overview](#overview)
- [Compatibility and Tested Environment](#compatibility-and-tested-environment)
- [What Does the Script Do?](#what-does-the-script-do)
- [Requirements](#requirements)
- [Installation](#installation)
- [Configuration](#configuration)
- [Running the Script](#running-the-script)
- [Validation Explained](#validation-explained)
- [Understanding the Results](#understanding-the-results)
- [Troubleshooting](#troubleshooting)
- [Important Notes](#important-notes)
- [Project Structure](#project-structure)
- [Reporting Issues](#reporting-issues)
- [Contributing](#contributing)
- [Disclaimer](#disclaimer)

---

## Overview

Greenbone Community Edition uses several feed containers to distribute vulnerability tests, security information, certificates, scan configurations, report formats and other supporting data.

Updating these feeds involves more than simply downloading new container images.

The updated data must also be copied into the appropriate Docker volumes and subsequently loaded by the relevant Greenbone services.

Depending on the amount of updated data and the environment, this process can take several minutes or considerably longer.

This utility brings the manual update and validation process together into one executable Bash script.

### Key features

- Downloads the latest available feed container images.
- Starts the feed containers to populate persistent volumes.
- Checks the health of all seven feed containers.
- Verifies PostgreSQL, GVMD and scanner availability.
- Rebuilds GVMD data objects.
- Validates CERT database records.
- Checks SCAP and CERT feed timestamps.
- Verifies available report formats through GMP.
- Reviews GVMD and OSPD scanner logs.
- Displays the final Docker service status.
- Generates a timestamped execution log.

## Compatibility and Tested Environment

The script has been developed and tested against the following Greenbone Community Edition environment:

| Component | Tested version |
|---|---|
| Greenbone Vulnerability Manager (GVMD) | 26.46.0 |
| GVMD database revision | 283 |
| Greenbone Community Feed release | 24.10 |
| Deployment method | Greenbone Community Containers |
| Container orchestration | Docker Compose v2 |
| Operating environment | Linux |

**Compatibility statement**

The versions listed above represent the environment in which this script has been tested.

Other GVMD versions, database revisions, Community Feed releases and Docker Compose configurations have not necessarily been tested or verified.

The script uses specific Docker Compose service names, PostgreSQL database tables, GVMD commands and GMP functionality. Changes in Greenbone components or database structures may affect compatibility.

If you are using a different version, please test the script in a suitable environment before using it on an operational deployment.

Compatibility reports and contributions from users running other versions are welcome.

### Important: Production deployment considerations

Greenbone's official Community Containers documentation explicitly states that its container setup guide is intended for users who want to test new features or become familiar with Greenbone Community Edition. It is not intended for production setups.

This utility does not change that limitation or provide production certification, official Greenbone support or a production deployment guarantee.

Administrators should assess their deployment architecture, security requirements, backup arrangements, availability requirements and operational support independently.

Official documentation:

https://greenbone.github.io/docs/latest/22.4/container/

## What Does the Script Do?

The script performs 11 automated steps.

| Step | Operation | Description |
|---|---|---|
| 1 | Pre-flight checks | Checks dependencies, Docker, Compose configuration and prevents concurrent executions. |
| 2 | Pull feed images | Downloads all seven Greenbone feed images. |
| 3 | Start feed containers | Starts the feed containers to populate persistent volumes. |
| 4 | Feed health checks | Waits for all seven feed containers to become healthy. |
| 5 | Core service checks | Verifies PostgreSQL, GVMD and OpenVAS scanner availability. |
| 6 | GVMD data rebuild | Rebuilds configurations, port lists and report formats from feed data. |
| 7 | CERT database validation | Checks CERT-Bund and DFN-CERT database records. |
| 8 | SCAP/CERT validation | Checks SCAP and CERT feed timestamps. |
| 9 | GMP validation | Queries GVMD and checks the availability of report formats. |
| 10 | Log review | Reviews GVMD and OSPD logs for feed-loading messages, warnings and errors. |
| 11 | Final status | Displays the final Docker Compose service status and execution summary. |

## Requirements

The script is designed for Linux environments running Greenbone Community Edition through Docker Compose.

### Software requirements

| Requirement | Purpose |
|---|---|
| Linux | Host operating system |
| Bash | Executes the script |
| Docker Engine | Container management |
| Docker Compose v2 | Container orchestration |
| flock | Prevents concurrent script execution |
| awk | Processes database query results |
| grep | Validates output and searches logs |
| tee | Writes execution output to the log file |
| mktemp | Creates temporary validation files |

Additional requirements:

- Root or sudo privileges.
- Internet access to download Greenbone feed images.
- A running Greenbone Community Edition deployment.
- An existing Docker Compose configuration.
- A working PostgreSQL database.
- A configured GVMD administrator account.
- A `gvm-tools` service in the Compose configuration for GMP validation.

**Compatibility:** The script uses specific Compose service names and CERT database tables. It is intended for deployments following the corresponding Greenbone Community Containers architecture. Other Compose configurations may require adjustments.

## Installation

### 1. Download the script

Clone the repository:

```bash
git clone https://github.com/0xsan-z/greenbone-manual-feed-update.git
```

Navigate into the directory:

```bash
cd greenbone-manual-feed-update
```

### 2. Make the script executable

```bash
chmod +x manual-feed-update.sh
```

### 3. Install the script

Copy it to `/opt/greenbone`:

```bash
sudo cp manual-feed-update.sh /opt/greenbone/manual-feed-update.sh
```

Ensure it is executable:

```bash
sudo chmod 750 /opt/greenbone/manual-feed-update.sh
```

## Configuration

The script contains a configuration section near the beginning.

Review the following variables before execution:

```bash
GREENBONE_DIR="/opt/greenbone"
COMPOSE_FILE="${GREENBONE_DIR}/compose.yaml"
PROJECT="greenbone-community-edition"

LOG_FILE="/var/log/greenbone-manual-feed-update.log"
LOCK_FILE="/var/lock/greenbone-feed-update.lock"

WAIT_TIMEOUT=3600
POLL_INTERVAL=15
```

| Variable | Description |
|---|---|
| `GREENBONE_DIR` | Location of the Greenbone installation. |
| `COMPOSE_FILE` | Docker Compose configuration file. |
| `PROJECT` | Docker Compose project name. |
| `LOG_FILE` | Location of the execution log. |
| `LOCK_FILE` | Prevents multiple update executions. |
| `WAIT_TIMEOUT` | Maximum time to wait for a feed container to become healthy, in seconds. |
| `POLL_INTERVAL` | Health-check polling interval, in seconds. |

**Important:** The default configuration assumes your Compose file is located at `/opt/greenbone/compose.yaml`.

If your installation uses a different location or project name, update the configuration accordingly.

## Running the Script

Execute the script using sudo:

```bash
sudo /opt/greenbone/manual-feed-update.sh
```

The script will automatically perform all 11 steps.

No additional commands are required during normal execution, although the GMP authentication check may request the GVMD administrator password.

### Execution log

All output is recorded in:

```text
/var/log/greenbone-manual-feed-update.log
```

To monitor the execution log:

```bash
sudo tail -f /var/log/greenbone-manual-feed-update.log
```

To review the most recent execution:

```bash
sudo tail -200 /var/log/greenbone-manual-feed-update.log
```

## Validation Explained

The script performs several checks to establish whether the feed update process and supporting services are operating correctly.

### Feed containers

The following seven feed containers are checked:

1. `notus-data`
2. `vulnerability-tests`
3. `scap-data`
4. `dfn-cert-data`
5. `cert-bund-data`
6. `report-formats`
7. `data-objects`

Each container must report a healthy Docker health status.

### Core services

The following services are checked:

- PostgreSQL (`pg-gvm`)
- Greenbone Vulnerability Manager (`gvmd`)
- OpenVAS Scanner (`ospd-openvas`)

PostgreSQL and GVMD must be healthy. OSPD must be running.

### GVMD data rebuild

The script executes:

```bash
gvmd --rebuild-gvmd-data=all
```

This forces GVMD to rebuild its feed-provided data objects, including:

- Scan configurations
- Port lists
- Report formats

### CERT database validation

The script checks the following database tables:

- `cert.cert_bund_advs`
- `cert.cert_bund_cves`
- `cert.dfn_cert_advs`
- `cert.dfn_cert_cves`

It verifies that all four tables contain records.

### SCAP and CERT timestamps

The script checks:

```text
/var/lib/gvm/scap-data/timestamp
/var/lib/gvm/cert-data/timestamp
```

It verifies that the timestamp files exist, contain data and have the expected 12-digit format.

### GMP report format validation

The script uses `gvm-tools` to query GVMD through the GMP Unix socket.

It checks for at least five report formats and verifies the availability of:

- Anonymous XML
- CSV Results
- PDF
- TXT
- XML

### Feed loading log review

The script retrieves the recent Docker logs for:

- GVMD
- OSPD OpenVAS

It searches for relevant feed-loading completion messages, warnings and errors.

**Note:** The absence of new feed-loading messages does not necessarily indicate a failure. If a feed has not changed, new import messages may not be generated.

The script also excludes known historical messages relating to invalid default usernames and OSPD broken-pipe connections from its relevant warning/error summary. This does not mean all such messages are harmless; investigate unexpected occurrences separately.

## Understanding the Results

At the end of execution, the script displays a validation summary.

A successful execution should show:

```text
============================================================
                 VALIDATION SUMMARY
============================================================

  [PASS] Feed image downloads
  [PASS] Seven feed containers healthy
  [PASS] PostgreSQL healthy
  [PASS] GVMD healthy
  [PASS] OpenVAS scanner running
  [PASS] GVMD configurations rebuilt
  [PASS] GVMD port lists rebuilt
  [PASS] GVMD report formats rebuilt
  [PASS] CERT database populated
  [PASS] SCAP timestamp valid
  [PASS] CERT timestamp valid
  [PASS] GMP report format verification
  [PASS] GVMD and OSPD log retrieval

  CERT database records: <total>

============================================================
```

### Final operator verification

After the script completes, open Greenbone Security Assistant (GSA).

Navigate to:

**Administration → Feed Status**

Check the following feed statuses:

| Feed | Expected status |
|---|---|
| NVT | Current |
| SCAP | Current |
| CERT | Current |
| GVMD_DATA | Current |

Also confirm that the scanner has finished loading its vulnerability tests.

Where possible, compare the GVMD NVT feed version with the scanner's VT feed version.

A successful script execution does not independently guarantee that all feed data has finished loading. The final feed status and scanner loading state must also be verified.

## Troubleshooting

### Feed container fails health validation

Check the relevant container:

```bash
sudo docker compose -p greenbone-community-edition \
  -f /opt/greenbone/compose.yaml \
  ps -a
```

Review its logs:

```bash
sudo docker compose -p greenbone-community-edition \
  -f /opt/greenbone/compose.yaml \
  logs --tail=100 vulnerability-tests
```

Replace the service name as required.

### GVMD data rebuild fails

Review GVMD logs:

```bash
sudo docker compose -p greenbone-community-edition \
  -f /opt/greenbone/compose.yaml \
  logs --tail=100 gvmd
```

Check database availability and ensure the feed data volumes are mounted correctly.

### GMP authentication fails

Check that:

- The GVMD administrator account exists.
- The supplied password is correct.
- The GVMD Unix socket is accessible.
- The `gvm-tools` container can communicate with GVMD.

### Scanner has not finished loading VTs

Review OSPD logs:

```bash
sudo docker compose -p greenbone-community-edition \
  -f /opt/greenbone/compose.yaml \
  logs --tail=100 ospd-openvas
```

Look for:

```text
Loading VTs.
```

And the completion message:

```text
Finished loading VTs.
```

Do not assume that downloading the feed images means the scanner has finished loading the vulnerability tests.

### Step 10 returns no new feed-loading messages

This can happen when the feeds have not changed or when no new loading operation has occurred.

Review the actual Docker logs:

```bash
sudo docker compose -p greenbone-community-edition \
  -f /opt/greenbone/compose.yaml \
  logs --no-color --since 24h gvmd ospd-openvas
```

An empty log search is not automatically a feed failure.

### More information

For additional troubleshooting, consult the official [Greenbone Community Documentation](https://greenbone.github.io/docs/latest/).

You can also visit the [Greenbone Community Forum](https://forum.greenbone.net/).

## Important Notes

- The script downloads the latest available feed images; it does not change your Greenbone subscription or feed entitlement.
- The script does not delete or recreate persistent Docker volumes.
- The script does not reset the GVMD database.
- The script does not create a new scanner or modify scanner credentials.
- The script does not initiate an authenticated vulnerability scan.
- Feed processing happens through the Greenbone services after the updated data becomes available.
- Initial feed synchronisation and subsequent loading can take several minutes or hours.
- Do not interrupt an active feed update without first understanding its current state.
- Always retain a suitable backup of your Greenbone database and persistent data volumes.

## Project Structure

The recommended repository structure is:

```text
greenbone-manual-feed-update/
│
├── README.md
│
├── manual-feed-update.sh
│
├── LICENSE
│
└── .gitignore
```

## Reporting Issues

Community feedback is welcome. If you encounter an issue, unexpected behaviour or compatibility problem, please report it through the GitHub Issues section.

**Before opening an issue:**

1. Check whether the issue has already been reported.
2. Confirm your Greenbone and GVMD versions.
3. Include your GVMD database revision and Community Feed release.
4. Describe the step where the problem occurred.
5. Include the relevant error message and execution output.
6. Explain what you expected to happen and what actually happened.

**Useful information to include:**

| Information | Example |
|---|---|
| GVMD version | 26.46.0 |
| Database revision | 283 |
| Community Feed release | 24.10 |
| Operating system | Ubuntu 24.04 |
| Docker version | Your installed version |
| Docker Compose version | Your installed version |
| Script version | Git tag or commit |
| Failed step | Step 10 – Log Review |

**Please remember:**

- Remove passwords, authentication tokens and other credentials before sharing logs.
- Redact public IP addresses, internal hostnames and other sensitive infrastructure information where appropriate.
- Do not upload complete configuration files containing secrets.
- Include only the relevant log sections needed to investigate the problem.

You can report problems here:

**[Open a GitHub Issue](../../issues/new)**

Compatibility reports from users running different Greenbone versions are particularly useful for improving the script.

## Contributing

Contributions, suggestions, bug reports and improvements are welcome.

If you find an issue:

1. Check whether it has already been reported.
2. Open a GitHub issue with a description of the problem.
3. Include relevant error messages and execution output.
4. Remove passwords, tokens, IP addresses and other sensitive information before sharing logs.

Pull requests are welcome for improvements, compatibility fixes and additional validation checks.

When submitting changes, please consider:

- Maintaining compatibility with existing supported environments.
- Avoiding destructive operations against persistent data.
- Providing clear error messages.
- Documenting any new requirements.
- Testing changes before submitting a pull request.

## Disclaimer

This is a community-maintained utility and is not an official Greenbone product or an officially supported Greenbone update mechanism.

It is provided as-is, without warranty.

The script does not provide production certification or guarantee the suitability, security or availability of any Greenbone deployment.

Greenbone's official Community Containers documentation states that its container setup guide is intended for testing and familiarisation, not production setups. Administrators are responsible for assessing whether their deployment architecture meets their operational and security requirements.

Always review scripts before running them with elevated privileges and maintain appropriate backups before performing feed updates.

For official installation, configuration and update guidance, refer to:

[Greenbone Community Documentation](https://greenbone.github.io/docs/latest/)

[Greenbone Community Forum](https://forum.greenbone.net/)

---

**If you find this utility useful, please consider giving the repository a star and contributing improvements for the Greenbone community.**
