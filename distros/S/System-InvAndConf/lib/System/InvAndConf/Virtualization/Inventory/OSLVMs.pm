package System::InvAndConf::Virtualization::Inventory::OSLVMs;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Virtualization::Inventory::OSLVMs - jails and containers

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Virtualization::Inventory::OSLVMs;

    my $oslvms = System::InvAndConf::Virtualization::Inventory::OSLVMs->collect;
    # { oslvms => [ ... ], oslvms_unread => ['docker'], oslvms_unread_errors => { docker => 'docker ps failed' } }

=head1 DESCRIPTION

Collects the OSLVMs, OS level virtualization machines, the jails and
containers that share the host's kernel, as hash refs, under C<oslvms>.
Hosted VMs are not OSLVMs, see L<System::InvAndConf::Virtualization::Inventory::VirtualMachines>.

Each source is only used if its tool is installed, and for those with a
daemon, if its socket is there, so a stopped Docker is no containers
rather than a failure. Each kind is read on its own, one whose tool is
there but fails being listed in C<oslvms_unread> with why in
C<oslvms_unread_errors>, so its OSLVMs, and what is read inside them,
are left alone rather than looking removed, and the rest still read.

- name :: The name.

- kind :: C<jail>, C<docker>, C<podman>, C<lxc>, C<incus>, C<lxd>, or
C<nspawn>.

- runtime_id :: The jail ID or container ID, if it has one.

- hostname :: Its hostname.

- path :: Its root on the host, if known.

- os_release :: The OS release inside it, such as C<Alpine Linux
v3.20>, or undef if it can not be read, such as when stopped.

- image, image_digest :: What it was made from, for containers.

- ip_addresses :: Its IP addresses, sorted and comma separated.

- managed_by :: What manages it, such as C<compose:$project>,
C<bastille>, C<iocage>, C<pot>, C<appjail>, or C<ezjail>.

- running :: 1 or 0.

- pid :: For running LXC, Incus, LXD, and nspawn containers, the pid of
a process inside, for reaching its root via C</proc/$pid/root>. It
changes each time the container starts.

- raw :: Hash ref of extras, such as C<image_id> for Docker and Podman.

How busy an OSLVM is, is left to monitoring.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=cut

1;
