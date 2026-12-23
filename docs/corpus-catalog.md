# Curated Official Document Corpus (30 Verified Documents)

This starter corpus spans **Windows Server, Azure, Citrix, Networking, and Virtualization**, covering all four thesis demonstration scenarios and setup prerequisites using verified HTTP 200 official URLs.

## Scenario Coverage Matrix

| Demo Scenario | Covered By Document IDs |
| :--- | :--- |
| **1. DNS Resolution Failure** | `DOC-01`, `DOC-02`, `DOC-03`, `DOC-04`, `DOC-05`, `DOC-06`, `DOC-21`, `DOC-22`, `DOC-27` |
| **2. Unreachable Service Endpoint** | `DOC-07`, `DOC-08`, `DOC-09`, `DOC-10`, `DOC-11`, `DOC-12`, `DOC-13`, `DOC-14`, `DOC-24`, `DOC-25`, `DOC-26`, `DOC-29` |
| **3. Certificate Warning** | `DOC-15`, `DOC-16`, `DOC-28` |
| **4. Virtual Desktop Registration Failure** | `DOC-17`, `DOC-18`, `DOC-19`, `DOC-20`, `DOC-23`, `DOC-30` |

---

## Document List (Allow-Listed Official Domains Only)

| ID | Title | Product | Version | Doc Type | Scenario / Role | Official URL |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `DOC-01` | Troubleshooting Guidance: DNS | Windows Server | 2022 | HTML | Scenario 1: DNS client/server checks | `https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/troubleshoot-dns-guidance` |
| `DOC-02` | DNS Client Resolution Timeouts | Windows Server | 2022 | HTML | Scenario 1: Resolver timeouts & retries | `https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-client-resolution-timeouts` |
| `DOC-03` | DNS Queries to Some Domains Fail | Windows Server | 2022 | HTML | Scenario 1: EDNS0 and oversized packets | `https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-name-queries-not-success` |
| `DOC-04` | Error 0xA8B When Resolving DNS Names | Windows Server | 2022 | HTML | Scenario 1: Error code `0xA8B` DNS check | `https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/error-0xa8b-resolve-dns-fail` |
| `DOC-05` | Azure Private Endpoint DNS Zone Values | Azure | current | HTML | Scenario 1: Cloud Private Link DNS zones | `https://learn.microsoft.com/en-us/azure/private-link/private-endpoint-dns` |
| `DOC-06` | Azure Private Endpoint DNS Integration | Azure | current | HTML | Scenario 1: Private DNS setup & verification | `https://learn.microsoft.com/en-us/azure/private-link/private-endpoint-dns-integration` |
| `DOC-07` | TCP/IP Connectivity Issues Troubleshooting | Networking | Windows | HTML | Scenario 2: Layer 3/4 reachability checks | `https://learn.microsoft.com/en-us/troubleshoot/windows-client/networking/tcp-ip-connectivity-issues-troubleshooting` |
| `DOC-08` | TCP Three-Way Handshake Failure | Windows Server | 2022 | HTML | Scenario 2: SYN/ACK drops & port blocks | `https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/tcp-three-way-handshake-fails` |
| `DOC-09` | Guidance for Troubleshooting TCP/IP Performance | Windows Server | 2022 | HTML | Scenario 2: Latency, retransmissions, MTU | `https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/troubleshoot-tcp-ip-performance-guidance` |
| `DOC-10` | Error 0x80090322 Connecting via WinRM | Windows Server | 2022 | HTML | Scenario 2: WinRM remote endpoint SPN error | `https://learn.microsoft.com/en-us/troubleshoot/windows-server/system-management-components/error-0x80090322-when-connecting-powershell-to-remote-server-via-winrm` |
| `DOC-11` | Azure Network Security Groups Overview | Azure | current | HTML | Scenario 2: Setup & NSG rule evaluation | `https://learn.microsoft.com/en-us/azure/virtual-network/network-security-groups-overview` |
| `DOC-12` | IP Flow Verify Overview (Azure Network Watcher) | Azure | current | HTML | Scenario 2: NSG packet filter verification | `https://learn.microsoft.com/en-us/azure/network-watcher/ip-flow-verify-overview` |
| `DOC-13` | NSG Diagnostics Overview (Azure Network Watcher) | Azure | current | HTML | Scenario 2: Traffic filter diagnostics | `https://learn.microsoft.com/en-us/azure/network-watcher/nsg-diagnostics-overview` |
| `DOC-14` | What Is Azure Bastion? | Azure | current | HTML | Scenario 2: Bastion ports & NSG prerequisites | `https://learn.microsoft.com/en-us/azure/bastion/bastion-overview` |
| `DOC-15` | How to Configure WinRM for HTTPS | Windows Server | 2022 | HTML | Scenario 3: Setup & cert SAN/EKU checks | `https://learn.microsoft.com/en-us/troubleshoot/windows-client/system-management-components/configure-winrm-for-https` |
| `DOC-16` | Export Root Certification Authority Certificate | Windows Server | 2022 | HTML | Scenario 3: Trusted root CA chain setup | `https://learn.microsoft.com/en-us/troubleshoot/windows-server/certificates-and-public-key-infrastructure-pki/export-root-certification-authority-certificate` |
| `DOC-17` | VDA Registration | Citrix | 2402 LTSR | HTML | Scenario 4: Registration flow, ListOfDDCs, Kerberos | `https://docs.citrix.com/us/en/citrix-virtual-apps-desktops/2402-ltsr/manage-deployment/vda-registration.html` |
| `DOC-18` | Delivery Controllers | Citrix | 2402 LTSR | HTML | Scenario 4: Controller setup & discovery | `https://docs.citrix.com/us/en/citrix-virtual-apps-desktops/2402-ltsr/manage-deployment/delivery-controllers.html` |
| `DOC-19` | Install VDAs | Citrix | 2402 LTSR | HTML | Scenario 4: Setup prerequisites & ports | `https://docs.citrix.com/us/en/citrix-virtual-apps-desktops/2402-ltsr/install-configure/install-vdas.html` |
| `DOC-20` | Hyper-V Virtualization Overview | Virtualization | Windows Server 2022 | HTML | Scenario 4: Hypervisor VM prerequisites | `https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/overview` |
| `DOC-21` | Install and Configure DNS Server on Windows Server | Windows Server | 2022 | HTML | DNS server setup and forwarding | `https://learn.microsoft.com/en-us/windows-server/networking/dns/quickstart-install-configure-dns-server` |
| `DOC-22`, `DOC-27` | Set Up DNS Forwarding in Windows Server | Windows Server | 2022 | HTML | DNS server setup and forwarding | `https://learn.microsoft.com/en-us/windows-server/networking/dns/configure-dns-forwarding` |
| `DOC-23` | System requirements for Hyper-V on Windows Server | Virtualization | Windows Server 2022 | HTML | vda_registration_failure | `https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/host-hardware-requirements` |
| `DOC-24` | Azure Bastion configuration settings | Azure | current | HTML | unreachable_service_endpoint | `https://learn.microsoft.com/en-us/azure/bastion/configuration-settings` |
| `DOC-25` | Azure Bastion network security group rules | Azure | current | HTML | unreachable_service_endpoint | `https://learn.microsoft.com/en-us/azure/bastion/bastion-nsg` |
| `DOC-26` | Manage network security groups and associations | Azure | current | HTML | unreachable_service_endpoint | `https://learn.microsoft.com/en-us/azure/virtual-network/manage-network-security-group` |
| `DOC-27` | Manage Azure private endpoint DNS zone groups | Azure | current | HTML | dns_resolution_failure | `https://learn.microsoft.com/en-us/cli/azure/network/private-endpoint/dns-zone-group?view=azure-cli-latest` |
| `DOC-28` | Installation and configuration for Windows Remote Management | Windows Server | 2022 | HTML | certificate_warning | `https://learn.microsoft.com/en-us/windows/win32/winrm/installation-and-configuration-for-windows-remote-management` |
| `DOC-29` | Windows ping command and Path MTU discovery | Windows Server | 2022 | HTML | unreachable_service_endpoint | `https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/ping` |
| `DOC-30` | Citrix Virtual Apps and Desktops 2402 LTSR technical overview | Citrix | 2402 LTSR | HTML | vda_registration_failure | `https://docs.citrix.com/us/en/citrix-virtual-apps-desktops/2402-ltsr/technical-overview.html` |
