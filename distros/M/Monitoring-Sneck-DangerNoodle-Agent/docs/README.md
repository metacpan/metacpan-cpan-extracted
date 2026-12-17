# Documentation

- [Install](install.md) :: Installing, registering, the service files,
  and upgrading.
- [Commands](commands.md) :: Every `agent_dangernoodle` command and its
  options.
- [Configuration](configuration.md) :: The base dir, its files, and
  every setting in `agent.json`.
- [Tasks](tasks.md) :: How tasks run, time out, stream, and
  upload, and limiting job types.
- [Package Upgrades](package-upgrades.md) :: What `package_upgrade`
  runs on each OS, and how it keeps from prompting.
- [Package Jobs](packages.md) :: `package` tasks, with dry runs, and
  `package_config` tasks from the CMDB.
- [Service Jobs](services.md) :: `service` tasks, starting, stopping,
  enabling, and the like, and what is protected.
- [Repo Jobs](repos.md) :: `repo` tasks, repo keys, and `repo_config`
  tasks from the CMDB.
- [Files Jobs](files.md) :: `files_deploy` tasks, writing files from the
  CMDB, where they may go, checks, and restarting services after.
- [User Jobs](users.md) :: `user_config` tasks, setting up local users,
  groups, and SSH keys from the CMDB, and what is refused.
- [Time Jobs](time.md) :: `time_config` tasks, setting up the timezone,
  hardware clock, NTP daemon, and its servers.
- [Network Jobs](network.md) :: `network_config` tasks, setting up
  interfaces, addresses, and routes, always with confirm or roll back.
- [Boot Jobs](boot.md) :: `boot_config` tasks, setting up GRUB's kernel
  params and settings, or FreeBSD's `loader.conf`.
- [Share Jobs](shares.md) :: `share_config` tasks, setting up NFS exports
  and Samba shares.
- [BMC Jobs](bmc.md) :: `bmc_config` tasks, setting up BMC users,
  cipher suites, and LAN settings.
- [Logging Jobs](logging.md) :: `logging_config` tasks, setting up
  remote syslog, journald retention, and log rotation.
- [DHCP Server Jobs](dhcp-server.md) :: `dhcp_server_config` tasks,
  setting up the scopes and reservations of Kea or dnsmasq.
- [Locale Jobs](locale.md) :: `locale_config` tasks, setting up the
  default locale and which locales there are, jails included.
- [Kernel Jobs](kernel.md) :: `kernel_config` tasks, setting up sysctls
  and kernel modules from the CMDB, blacklisting, and what is
  refused.
- [Storage Jobs](storage.md) :: `mount_config` and `zfs_config` tasks,
  setting up mounts, swap, and ZFS datasets from the CMDB.
- [Config Units](config-units.md) :: How each System::InvAndConf config
  unit gets a job type, those of areas from other distros included.
- [Multi Tasks](multi.md) :: `multi` tasks, several steps in one, with
  conditions and what a failure does, and `ensure` tasks, setting
  up everything from the CMDB.
- [Confirm or Roll Back](confirm.md) :: Putting back what a task changed
  if the endpoint cannot be reached after it.
- [Inventory](inventory.md) :: What is reported, and how often.
  - [Where It Comes From](inventory/sources.md) :: The files and tools
    read on Linux and FreeBSD.
  - [OSLVMs and Virtual Machines](inventory/oslvms.md) :: Jails,
    containers, and hosted VMs.
  - [Packages and Vulnerabilities](inventory/packages.md) :: Packages,
    repos, and vulnerabilities, inside OSLVMs too, and Trivy.
- [Sneck](sneck.md) :: Sending sneck results, and sneckaries for
  canaries.
- [Signing](signing.md) :: Signed jobs, signed crons, and keyrings.

For the server side, see the
[DangerNoodle Docs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/README.md).
