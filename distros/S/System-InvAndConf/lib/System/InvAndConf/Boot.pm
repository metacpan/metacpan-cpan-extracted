package System::InvAndConf::Boot;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use parent                     qw(System::InvAndConf::Area);
use System::InvAndConf::Util   qw();
use System::InvAndConf::Sysctl qw();

=head1 NAME

System::InvAndConf::Boot - firmware, Secure Boot, TPM, boot loader settings, kernel command line, and boot environments, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending. Boot goes after the
# kernel unit, as its loader.conf edit starts from what that one leaves.
our %AREA = ( configs => [ { key => 'boot', module => 'System::InvAndConf::Boot::Config', after => ['kernel'] } ] );

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	boot => {
		path   => 'boot.summary',
		fields => {
			firmware      => 'text',
			secure_boot   => 'boolean',
			tpm           => 'boolean',
			tpm_version   => 'text',
			loader        => 'text',
			cmdline       => 'text',
			kernel_params => 'text',
		},
		# There is only ever the one.
		key => [],
		max => 1,
	},
	boot_settings => {
		index  => ['name'],
		path   => 'boot.loader.settings',
		fields => {
			source => 'text',
			name   => 'text',
			value  => 'text_empty',
		},
		key => [qw(source name)],
		max => 1024,
	},
	boot_environments => {
		path   => 'boot.environments',
		fields => {
			name          => 'text',
			active        => 'boolean',
			active_reboot => 'boolean',
			temporary     => 'boolean',
			created       => 'text',
		},
		key => ['name'],
		max => 1024,
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected. The loader uses the
# firmware, so comes after it.
our @PARTS = (
	{ key => 'firmware',     module => 'System::InvAndConf::Boot::Inventory::Firmware' },
	{ key => 'loader',       module => 'System::InvAndConf::Boot::Inventory::Loader' },
	{ key => 'cmdline',      module => 'System::InvAndConf::Boot', method => 'collect_cmdline' },
	{ key => 'summary',      module => 'System::InvAndConf::Boot', method => 'summary' },
	{ key => 'environments', module => 'System::InvAndConf::Boot::Inventory::Environments' },
);

=head1 SYNOPSIS

    use System::InvAndConf::Boot;

    my $boot = System::InvAndConf::Boot->collect;
    # { firmware => { firmware => 'uefi', secure_boot => 0, tpm => 1, tpm_version => '2.0' },
    #   loader   => { loader => 'grub', settings => [ ... ], raw => { ... } },
    #   cmdline  => { cmdline => 'BOOT_IMAGE=/boot/vmlinuz-6.12.48+deb13-amd64 root=UUID=... ro quiet',
    #                 kernel_params => 'root=UUID=... ro quiet' } }

=head1 DESCRIPTION

The entry point of the boot area, C<boot> in the report of
L<System::InvAndConf/collect>. Reads how the host boots, for an
inventory. Setting the loader up is L<System::InvAndConf::Boot::Config>.

The parts are...

- firmware :: L<System::InvAndConf::Boot::Inventory::Firmware>, UEFI or
BIOS, Secure Boot, and the TPM.

- loader :: L<System::InvAndConf::Boot::Inventory::Loader>, the boot
loader in use and its settings.

- cmdline :: L</collect_cmdline>, the kernel command line.

- summary :: L</summary>, how the host boots as one row, from the three
before it. Skipped if the firmware or loader was.

- environments :: L<System::InvAndConf::Boot::Inventory::Environments>,
FreeBSD boot environments, when booted from ZFS. Skipped off FreeBSD,
and if C<bectl list> fails.

Jails and containers boot with their host, so there is nothing to read
in them.

=head1 METHODS

=head2 collect

Collects the parts and returns the area's tree, a hash ref with a key
for each part collected, holding what its module gives. Returns undef in
a jail or container. Takes the options of
L<System::InvAndConf::Area/collect_parts>, such as C<want> and C<os>,
and C<container>, 1 or 0, to say if in a container instead of finding
out, for tests. A part that could not be collected is left out and its
path put in C<skipped> of C<collected>, if given.

    my $boot = System::InvAndConf::Boot->collect( want => ['boot.cmdline'] );
    # { cmdline => { cmdline => '...', kernel_params => '...' } }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return undef if in_container(%opts);

	return $class->SUPER::collect(%opts);
}

=head2 collect_cmdline

Returns the kernel command line, as C<boot.cmdline> of the report, a
hash ref of...

- cmdline :: The kernel command line, from C</proc/cmdline>, with
whitespace collapsed. Undef on FreeBSD, which has none, its loader
settings taking its place, or if it can not be read.

- kernel_params :: C<cmdline> without C<BOOT_IMAGE> and C<initrd>, which
change with each kernel, so the same params can be searched for across
kernels, see L</kernel_params>.

Takes C<os>, as C<$OSNAME>, defaulting to this system's.

    my $cmdline = System::InvAndConf::Boot->collect_cmdline;
    # { cmdline => 'BOOT_IMAGE=/boot/vmlinuz-6.12 root=UUID=x ro quiet', kernel_params => 'root=UUID=x ro quiet' }

=cut

sub collect_cmdline {
	my ( $class, %opts ) = @_;

	my %cmdline = ( cmdline => undef, kernel_params => undef );
	return \%cmdline if ( $opts{os} // $OSNAME ) eq 'freebsd';

	my $text = System::InvAndConf::Util::read_root('/proc/cmdline');
	return \%cmdline if !defined($text);
	$text =~ s/\s+/ /g;
	$text =~ s/ \z//;
	$cmdline{cmdline}       = $text;
	$cmdline{kernel_params} = kernel_params($text);

	return \%cmdline;
} ## end sub collect_cmdline

=head2 summary

Returns how the host boots as the one row of an inventory, as
C<boot.summary> of the report, from the parts collected before it, a
hash ref of what C<boot.firmware> gives, C<loader> and C<raw> of
C<boot.loader>, and C<cmdline> and C<kernel_params> of C<boot.cmdline>,
undef without it.

Takes C<collected>, the report so far. Without C<boot.firmware> or
C<boot.loader> in it, dies with the error that was skipped for, or
returns undef if there was none, see L<System::InvAndConf::Area/needed>.

    my $summary = System::InvAndConf::Boot->summary( collected => $report );
    # { firmware => 'uefi', secure_boot => 1, tpm => 1, tpm_version => '2.0', loader => 'grub',
    #   cmdline => 'BOOT_IMAGE=/vmlinuz ro quiet', kernel_params => 'quiet', raw => { ... } }

=cut

sub summary {
	my ( $class, %opts ) = @_;

	my $firmware = System::InvAndConf::Area::needed( $opts{collected}, 'boot.firmware' ) // return undef;
	my $loader   = System::InvAndConf::Area::needed( $opts{collected}, 'boot.loader' )   // return undef;
	my $cmdline  = System::InvAndConf::Area::found( $opts{collected}, 'boot.cmdline' ) // {};

	return {
		%{$firmware},
		loader        => $loader->{loader},
		cmdline       => $cmdline->{cmdline},
		kernel_params => $cmdline->{kernel_params},
		raw           => $loader->{raw},
	};
} ## end sub summary

=head1 FUNCTIONS

=head2 in_container

Returns 1 if in a jail or container, else 0. On FreeBSD via
C<security.jail.jailed>, on Linux via
L<System::InvAndConf::Host::Inventory::Host::backends::Linux/virtualization>.

Takes C<os>, as C<$OSNAME>, defaulting to this system's, and
C<container>, which if given is returned instead, for tests.

    System::InvAndConf::Boot::in_container();    # 0

=cut

sub in_container {
	my (%opts) = @_;

	return $opts{container} ? 1 : 0 if defined( $opts{container} );

	my $os = $opts{os} // $OSNAME;
	return System::InvAndConf::Sysctl::jailed() if $os eq 'freebsd';

	require System::InvAndConf::Host::Inventory::Host::backends::Linux;
	my $virtualization = System::InvAndConf::Host::Inventory::Host::backends::Linux->virtualization;

	return ( ( $virtualization->{virtualization_type} // '' ) eq 'container' ) ? 1 : 0;
} ## end sub in_container

=head2 kernel_params

Returns a kernel command line without C<BOOT_IMAGE> and C<initrd>, or
undef if nothing is left.

    kernel_params('BOOT_IMAGE=/boot/vmlinuz-6.12 root=UUID=x ro quiet');    # 'root=UUID=x ro quiet'

=cut

sub kernel_params {
	my ($cmdline) = @_;

	my @params = grep { $_ ne '' && !/\A(?:BOOT_IMAGE|initrd)=/ } split( /\s+/, $cmdline // '' );
	return undef if !@params;

	return join( ' ', @params );
}

1;
