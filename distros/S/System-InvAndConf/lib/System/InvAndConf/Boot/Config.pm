package System::InvAndConf::Boot::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                       qw(-no_match_vars);
use System::InvAndConf::Steps                     qw();
use System::InvAndConf::Util                      qw();
use System::InvAndConf::Boot::Inventory::Firmware qw();
use System::InvAndConf::Boot::Inventory::Loader   qw();

=head1 NAME

System::InvAndConf::Boot::Config - setting GRUB's and systemd-boot's kernel params and settings, and FreeBSD's loader.conf, up

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The GRUB defaults file.
our $GRUB_FILE = '/etc/default/grub';

# The FreeBSD loader files, the main one edited and those read after it.
our $LOADER_FILE       = '/boot/loader.conf';
our $LOADER_LOCAL_FILE = '/boot/loader.conf.local';
our $LOADER_DROPIN_DIR = '/boot/loader.conf.d';
our $GRUB_DROPIN_DIR   = '/etc/default/grub.d';

# The kernel command line kernel-install puts in the entries of kernels
# installed later, for systemd-boot.
our $KERNEL_CMDLINE_FILE = '/etc/kernel/cmdline';

# Kernel params a wrong value of can keep a host from booting, so are
# only changed with allow_boot_params.
our %BOOT_PARAMS = map { $_ => 1 } qw(root rootflags rootfstype init resume BOOT_IMAGE initrd rd.break);

# loader.conf names a wrong value of can keep a host from booting.
our %BOOT_LOADER_NAMES = map { $_ => 1 } qw(vfs.root.mountfrom kernel currdev rootdev init_path module_path bootfile);

# GRUB settings a wrong value of can keep a host from booting.
our %BOOT_GRUB_NAMES = map { $_ => 1 } qw(GRUB_DEVICE GRUB_DEVICE_UUID GRUB_DISABLE_LINUX_UUID);

# loader.conf values systemd-boot takes as true, for turning the editor on.
our %SYSTEMD_BOOT_TRUE = map { $_ => 1 } qw(1 yes y true t on);

# systemd-boot's EFI variables, as set by bootctl, which win over the
# loader.conf key of the same name.
our %SYSTEMD_BOOT_EFI_VARS = ( timeout => 'bootctl set-timeout', default => 'bootctl set-default' );

=head1 SYNOPSIS

    use System::InvAndConf::Boot::Config;

    my @errors = System::InvAndConf::Boot::Config->check_config($config);
    my $plan   = System::InvAndConf::Boot::Config->plan(
        config => {
            kernel_params => { set => { mitigations => 'off' }, flags => ['quiet'], absent => ['splash'] },
            grub          => { GRUB_TIMEOUT => 3 },
        },
    );
    my $result = System::InvAndConf::Boot::Config->apply($plan);

=head1 DESCRIPTION

Sets the boot loader up as a config says, in two steps, so what will be
done can be looked at or logged first:

- L</plan> :: Works out the steps from what is there now. Nothing is
changed.

- L</apply> :: Does them.

Nothing takes effect until the next boot, so a plan with steps has
C<reboot_needed> set.

- GRUB :: C</etc/default/grub> is edited a setting at a time, the rest
left alone, then C<grub.cfg> is made again, via C<update-grub>, else
C<grub2-mkconfig> or C<grub-mkconfig>, which only replace it once the
new one checks out. If that fails, C</etc/default/grub> is put back,
so the next run tries again. Kernel params go in C<GRUB_CMDLINE_LINUX_DEFAULT>,
and those wanted otherwise are taken out of C<GRUB_CMDLINE_LINUX> too.
Where boot loader spec entries hold the kernel args, as on RHEL, they
are changed via C<grubby --update-kernel=ALL> as well. Debian also reads
C</etc/default/grub.d/*.cfg> after it, so a setting one of those sets
too is refused, as the edit would not take.

- FreeBSD :: C</boot/loader.conf> is edited a name at a time, the rest
left alone. When the kernel unit edits it too in the same run, this
edit starts from what that one writes, so fails if that one did. A
name C</boot/loader.conf.local> or C</boot/loader.conf.d> sets too is
refused, as those are read after it. C<*_load> names are
kernel modules, set up by L<System::InvAndConf::Kernel::Config>, so are not taken.

- systemd-boot :: Kernel params go in the C<options> lines of each Type #1
entry in C<loader/entries> on the EFI system partition, and the
extended boot loader partition if there is one, several C<options>
lines being joined into one, and in C</etc/kernel/cmdline>, which
kernel-install puts in the entries of kernels installed later. If
C</etc/kernel/cmdline> is not there, it is made from C</proc/cmdline>,
minus C<BOOT_IMAGE> and C<initrd>, if anything changes. If any entry is
named after C</etc/machine-id> or has its C<machine-id>, only those are
edited, as the others are for other installs sharing the partition.
C<systemd_boot> keys are set in C<loader/loader.conf> on the EFI system
partition. Nothing needs making again. Files there are not chmod or
chowned, as it is FAT.

Commands are run without a shell, with C<LC_ALL=C> and a PATH including
the sbin dirs. Files are written via
L<System::InvAndConf::Steps/apply_file_step>, to a temp file renamed
into place, an edit checked to still be what the plan was made from.
Anything but a dry-run plan needs root. Paths go through
L<System::InvAndConf::Util/root_path>, for tests.

=head2 Config

A hash ref of...

- kernel_params :: Linux only, a hash ref of C<set>, names to values,
such as C<< mitigations => 'off' >>, C<flags>, an array ref of params
without a value, such as C<quiet>, and C<absent>, an array ref of names
taken out, with or without a value.

- grub :: GRUB settings to values, such as C<< GRUB_TIMEOUT => 3 >>.
C<GRUB_CMDLINE_LINUX> and C<GRUB_CMDLINE_LINUX_DEFAULT> are set via
C<kernel_params>.

- systemd_boot :: systemd-boot C<loader.conf> keys to values, such as
C<< timeout => 3 >> or C<< editor => 'no' >>. Keys are lower case
letters, digits, and C<->.

- loader :: FreeBSD only, a hash ref of C<set>, names to values, and
C<absent>, names taken out of C</boot/loader.conf>.

- allow_boot_params :: Change what is otherwise refused as able to keep
the host from booting, see L</Refused>.

Parts left out are left alone, as are params and names not given.

=head2 Refused

These are skipped and fail the plan...

- Changing a param in C<%BOOT_PARAMS>, such as C<root> or C<init>, a
loader name in C<%BOOT_LOADER_NAMES>, such as C<vfs.root.mountfrom>, or
a GRUB setting in C<%BOOT_GRUB_NAMES>, without C<allow_boot_params>.

- Turning systemd-boot's C<editor> on without C<allow_boot_params>, as
it lets anyone at the console change the kernel params, such as
C<init=/bin/sh>.

- A boot loader other than GRUB or systemd-boot on Linux, a part of the
config for another boot loader or OS, such as C<grub> on systemd-boot.

- GRUB without C</etc/default/grub>.

- GRUB settings or kernel params with none of C<update-grub>,
C<grub2-mkconfig>, or C<grub-mkconfig> to make C<grub.cfg> again. The
edit of C</etc/default/grub> is still in the steps, but the plan fails.

- systemd-boot kernel params where it boots unified kernel images, as
those need rebuilding, and signing for Secure Boot, which is not done
yet, or where there are no entries, its EFI system partition not being
found, or an entry without an C<options> line.

- A systemd-boot C<timeout> or C<default> set by C<bootctl set-timeout>
or C<set-default>, as the EFI variable wins over C<loader.conf>.

- A setting a file read after the one edited also sets.

- A kernel command line the edited file builds from a command or a
variable not set before it, as what it ends up as can not be told.

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine.

    my @errors = System::InvAndConf::Boot::Config->check_config( { grub => { GRUB_CMDLINE_LINUX => 'quiet' } } );
    # ( 'grub GRUB_CMDLINE_LINUX is set via kernel_params' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors;
	push(
		@errors,
		System::InvAndConf::Util::unknown_keys(
			$config, undef, qw(kernel_params grub systemd_boot loader allow_boot_params)
		)
	);
	push( @errors, System::InvAndConf::Util::flag_errors( $config, 'allow_boot_params' ) );

	if ( defined( $config->{kernel_params} ) ) {
		my $params = $config->{kernel_params};
		if ( ref($params) ne 'HASH' ) {
			push( @errors, 'kernel_params is not a hash of set, flags, and absent' );
		} else {
			push( @errors, System::InvAndConf::Util::unknown_keys( $params, 'kernel_params', qw(set flags absent) ) );
			my $set = $params->{set} // {};
			if ( ref($set) ne 'HASH' ) {
				push( @errors, 'kernel_params set is not a hash of names to values' );
				$set = {};
			}
			my %named;
			foreach my $name ( sort( keys( %{$set} ) ) ) {
				if ( !valid_param_name($name) ) {
					push( @errors, 'kernel param name "' . $name . '" is not valid' );
				} elsif ( !valid_param_value( $set->{$name} ) ) {
					push( @errors,
							  'value of kernel param '
							. $name
							. ' may not have whitespace, quotes, $, `, \, or control characters' );
				}
				$named{$name}++;
			} ## end foreach my $name ( sort( keys( %{$set} ) ) )
			foreach my $list (qw(flags absent)) {
				my $names = $params->{$list} // [];
				if ( ref($names) ne 'ARRAY' ) {
					push( @errors, 'kernel_params ' . $list . ' is not an array of names' );
					next;
				}
				foreach my $name ( @{$names} ) {
					if ( !valid_param_name($name) ) {
						push( @errors, 'kernel param name "' . ( $name // '' ) . '" is not valid' );
						next;
					}
					push( @errors, 'kernel param ' . $name . ' is given more than once' ) if $named{$name}++;
				}
			} ## end foreach my $list (qw(flags absent))
		} ## end else [ if ( ref($params) ne 'HASH' ) ]
	} ## end if ( defined( $config->{kernel_params} ) )

	if ( defined( $config->{grub} ) ) {
		if ( ref( $config->{grub} ) ne 'HASH' ) {
			push( @errors, 'grub is not a hash of settings to values' );
		} else {
			foreach my $name ( sort( keys( %{ $config->{grub} } ) ) ) {
				if ( $name !~ /\AGRUB_[A-Z0-9_]+\z/ ) {
					push( @errors, 'grub setting "' . $name . '" is not GRUB_ followed by capitals, digits, or _' );
				} elsif ( $name =~ /\AGRUB_CMDLINE_LINUX(?:_DEFAULT)?\z/ ) {
					push( @errors, 'grub ' . $name . ' is set via kernel_params' );
				} elsif ( !valid_setting_value( $config->{grub}{$name} ) ) {
					push( @errors, 'value of grub ' . $name . ' may not have newlines, quotes, $, `, or \\' );
				}
			}
		} ## end else [ if ( ref( $config->{grub} ) ne 'HASH' ) ]
	} ## end if ( defined( $config->{grub} ) )

	if ( defined( $config->{systemd_boot} ) ) {
		if ( ref( $config->{systemd_boot} ) ne 'HASH' ) {
			push( @errors, 'systemd_boot is not a hash of loader.conf keys to values' );
		} else {
			foreach my $name ( sort( keys( %{ $config->{systemd_boot} } ) ) ) {
				if ( $name !~ /\A[a-z][a-z0-9\-]{0,63}\z/ ) {
					push( @errors, 'systemd_boot key "' . $name . '" is not lower case letters, digits, or -' );
				} elsif ( !valid_setting_value( $config->{systemd_boot}{$name} )
					|| $config->{systemd_boot}{$name} !~ /\S/ )
				{
					push( @errors,
							  'value of systemd_boot '
							. $name
							. ' may not be empty or have newlines, quotes, $, `, or \\' );
				}
			} ## end foreach my $name ( sort( keys( %{ $config->{systemd_boot...}})))
		} ## end else [ if ( ref( $config->{systemd_boot} ) ne 'HASH')]
	} ## end if ( defined( $config->{systemd_boot} ) )

	if ( defined( $config->{loader} ) ) {
		my $loader = $config->{loader};
		if ( ref($loader) ne 'HASH' ) {
			push( @errors, 'loader is not a hash of set and absent' );
		} else {
			push( @errors, System::InvAndConf::Util::unknown_keys( $loader, 'loader', qw(set absent) ) );
			my $set = $loader->{set} // {};
			if ( ref($set) ne 'HASH' ) {
				push( @errors, 'loader set is not a hash of names to values' );
				$set = {};
			}
			my $absent = $loader->{absent} // [];
			if ( ref($absent) ne 'ARRAY' ) {
				push( @errors, 'loader absent is not an array of names' );
				$absent = [];
			}
			foreach my $name ( sort( keys( %{$set} ) ), @{$absent} ) {
				if ( !defined($name) || $name !~ /\A[A-Za-z_][A-Za-z0-9_.\-]{0,127}\z/ ) {
					push( @errors, 'loader name "' . ( $name // '' ) . '" is not valid' );
				} elsif ( $name =~ /_load\z/ ) {
					push( @errors, 'loader ' . $name . ' loads a kernel module, which System::InvAndConf::Kernel::Config sets up' );
				}
			}
			foreach my $name ( sort( keys( %{$set} ) ) ) {
				if ( !valid_setting_value( $set->{$name} ) ) {
					push( @errors, 'value of loader ' . $name . ' may not have newlines, quotes, $, `, or \\' );
				}
				push( @errors, 'loader ' . $name . ' is both set and absent' )
					if grep { ( $_ // '' ) eq $name } @{$absent};
			}
		} ## end else [ if ( ref($loader) ne 'HASH' ) ]
	} ## end if ( defined( $config->{loader} ) )

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Returns a hash ref of...

- os :: The OS.

- root :: True if running as root.

- loader :: As from L<System::InvAndConf::Boot::Inventory::Loader/collect>.

- grub :: Hash ref of...

=over 4

- text :: C</etc/default/grub>, or undef.

- dropins :: The paths of the files read after it to their settings, as
from L</parse_settings>.

- mkconfig :: The command making C<grub.cfg>, or undef.

=back

- bls :: If the boot loader spec is used, a hash ref of C<args>, the
default kernel's args from C<grubby --info=DEFAULT>, else undef.

- loader_conf :: The same as C<grub>, for C</boot/loader.conf>.

- systemd_boot :: For systemd-boot, a hash ref of...

=over 4

- esp :: The EFI system partition, or undef.

- entries :: Array ref of hash refs of C<path> and C<text>.

- uki :: Array ref of the unified kernel images.

- kernel_cmdline :: C</etc/kernel/cmdline>, or undef.

- proc_cmdline :: C</proc/cmdline>.

- machine_id :: The machine ID.

- loader_conf :: Its C<loader.conf>, or undef.

- efi_vars :: C<timeout> and C<default> to their EFI variable's value,
if set.

=back

Takes C<os>, as C<$OSNAME>, defaulting to this system's.

    my $facts = System::InvAndConf::Boot::Config->facts;

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $os       = $opts{os} // $OSNAME;
	my $firmware = System::InvAndConf::Boot::Inventory::Firmware->collect( os => $os );
	my $loader   = System::InvAndConf::Boot::Inventory::Loader->collect( os => $os, firmware => $firmware->{firmware} );
	my %facts    = ( os => $os, root => ( $EUID == 0 ? 1 : 0 ), loader => $loader->{loader} );

	if ( $os eq 'freebsd' ) {
		my %dropins;
		foreach my $path ( $LOADER_LOCAL_FILE,
			System::InvAndConf::Boot::Inventory::Loader::dir_files( $LOADER_DROPIN_DIR, '.conf' ) )
		{
			my $text = System::InvAndConf::Util::read_root($path);
			$dropins{$path} = parse_settings($text) if defined($text);
		}
		$facts{loader_conf} = { text => System::InvAndConf::Util::read_raw($LOADER_FILE), dropins => \%dropins };
		return \%facts;
	} ## end if ( $os eq 'freebsd' )

	if ( ( $loader->{loader} // '' ) eq 'systemd-boot' ) {
		my $esp          = System::InvAndConf::Boot::Inventory::Loader::esp_path();
		my %systemd_boot = (
			esp            => $esp,
			entries        => [],
			uki            => [],
			kernel_cmdline => System::InvAndConf::Util::read_raw($KERNEL_CMDLINE_FILE),
			proc_cmdline   => System::InvAndConf::Util::read_root('/proc/cmdline'),
			machine_id     => System::InvAndConf::Boot::Inventory::Loader::machine_id(),
			loader_conf    => undef,
			efi_vars       => {},
		);
		if ( defined($esp) ) {
			my $entries = System::InvAndConf::Boot::Inventory::Loader::entries($esp);
			$systemd_boot{entries} = [ map { +{ path => $_->{path}, text => $_->{text} } } @{$entries} ];
			$systemd_boot{uki}     = [
				System::InvAndConf::Boot::Inventory::Loader::ukis($esp),
				map { $_->{path} } grep { $_->{uki} } @{$entries}
			];
			$systemd_boot{loader_conf} = System::InvAndConf::Util::read_raw( $esp . '/loader/loader.conf' );
		}
		my %efi_names = ( timeout => 'LoaderConfigTimeout', default => 'LoaderEntryDefault' );
		foreach my $name ( keys(%efi_names) ) {
			my $value = System::InvAndConf::Boot::Inventory::Loader::efi_var( $efi_names{$name} );
			$systemd_boot{efi_vars}{$name} = $value if defined($value);
		}
		$facts{systemd_boot} = \%systemd_boot;
		return \%facts;
	} ## end if ( ( $loader->{loader} // '' ) eq 'systemd-boot')

	my %dropins;
	foreach my $path ( System::InvAndConf::Boot::Inventory::Loader::dir_files( $GRUB_DROPIN_DIR, '.cfg' ) ) {
		my $text = System::InvAndConf::Util::read_root($path);
		$dropins{$path} = parse_settings($text) if defined($text);
	}
	$facts{grub} = {
		text     => System::InvAndConf::Util::read_raw($GRUB_FILE),
		dropins  => \%dropins,
		mkconfig => mkconfig_command(),
		bls      => undef
	};
	if ( defined( System::InvAndConf::Util::find_in_path('grubby') )
		&& System::InvAndConf::Boot::Inventory::Loader::dir_files( '/boot/loader/entries', '.conf' ) )
	{
		my $info = System::InvAndConf::Boot::Inventory::Loader::parse_shell_vars(
			System::InvAndConf::Util::run_command( 'grubby', '--info=DEFAULT' ) );
		my ($args) = map { $_->{value} } grep { $_->{name} eq 'args' } @{$info};
		$facts{grub}{bls} = { args => $args // '' };
	}

	return \%facts;
} ## end sub facts

=head2 plan

Works out how to set the boot loader up as a config says. Nothing is
changed. Dies saying why if it can not be done at all, such as a config
that is not valid.

- config :: See L</Config>. Required.

- dry_run :: Only say what would be done. The steps are put in
C<not_run>. Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given.

Returns a hash ref of...

- dry_run :: As given.

- reboot_needed :: 1 if anything is to be changed, as it only takes
effect at the next boot.

- skipped :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is C<kernel_param>, C<grub>, C<systemd_boot>,
or C<loader>.

- steps :: See L<System::InvAndConf::Steps/DESCRIPTION>.
Commands are C<mkconfig> or C<grubby>. Files are
C<write> or C<edit> steps, with C<no_perms> 1 for a file on the EFI
system partition, so its mode and owner are left alone, see
L<System::InvAndConf::Steps/apply_file_step>.

- not_run :: For a dry run, the steps.

    my $plan = System::InvAndConf::Boot::Config->plan( config => { grub => { GRUB_TIMEOUT => 3 } } );

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'boot loader', %opts );
	$plan->{reboot_needed} = 0;
	my $config = $opts{config};
	my %state  = ( plan => $plan, facts => $facts, opts => \%opts, config => $config, steps => [] );
	if ( ( $facts->{os} // $OSNAME ) eq 'freebsd' ) {
		foreach my $part (qw(kernel_params grub systemd_boot)) {
			System::InvAndConf::Steps::skip( $plan, $part eq 'kernel_params' ? 'kernel_param' : $part,
				$part, 'Linux only, FreeBSD uses loader', 1 )
				if defined( $config->{$part} );
		}
		_plan_loader( \%state, $config->{loader} ) if defined( $config->{loader} );
	} else {
		System::InvAndConf::Steps::skip( $plan, 'loader', 'loader',
			'FreeBSD only, Linux uses kernel_params, grub, and systemd_boot', 1 )
			if defined( $config->{loader} );
		my $loader = $facts->{loader} // 'unknown';
		if ( $loader eq 'systemd-boot' ) {
			System::InvAndConf::Steps::skip( $plan, 'grub', 'grub',
				'the boot loader is systemd-boot, which is set via systemd_boot', 1 )
				if defined( $config->{grub} );
			_plan_systemd_boot( \%state, $config )
				if defined( $config->{kernel_params} ) || defined( $config->{systemd_boot} );
		} else {
			System::InvAndConf::Steps::skip( $plan, 'systemd_boot', 'systemd_boot',
				'the boot loader is ' . $loader . ', not systemd-boot', 1 )
				if defined( $config->{systemd_boot} );
			_plan_grub( \%state, $config ) if defined( $config->{kernel_params} ) || defined( $config->{grub} );
		}
	} ## end else [ if ( ( $facts->{os} // $OSNAME ) eq 'freebsd')]

	# each file its own, and the commands, which put them into effect, not
	# run if one before them failed
	my @file_groups;
	foreach my $step ( @{ $state{steps} } ) {
		if ( defined( $step->{command} ) ) {
			$step->{needs} = [@file_groups];
		} else {
			$step->{group} = $step->{path};
			push( @file_groups, $step->{path} );
		}
	}
	System::InvAndConf::Steps::add_steps( $plan, @{ $state{steps} } );
	$plan->{reboot_needed} = 1 if @{ $state{steps} };

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. Each file is its own group, and
the commands, which put them into effect, need those before them, so are
not run if one failed.

    my $result = System::InvAndConf::Boot::Config->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head1 FUNCTIONS

=head2 valid_param_name

Returns 1 if a kernel param name is letters, digits, C<.>, C<_>, and
C<->, starting with a letter or digit, else 0.

    valid_param_name('mitigations');    # 1

=cut

sub valid_param_name {
	my ($name) = @_;

	return ( defined($name) && !ref($name) && $name =~ /\A[A-Za-z0-9][A-Za-z0-9._\-]{0,127}\z/ ) ? 1 : 0;
}

=head2 valid_param_value

Returns 1 if a kernel param value is a string or number of printable
ASCII without whitespace, quotes, C<$>, C<`>, or C<\>, else 0. It goes in
C<GRUB_CMDLINE_LINUX_DEFAULT>, which the shell reads.

    valid_param_value('off');    # 1

=cut

sub valid_param_value {
	my ($value) = @_;

	return 0 if !defined($value) || ref($value);
	# printable ASCII, no space
	return 0 if "$value" !~ /\A[\x21-\x7e]{1,1024}\z/;
	# nothing the shell does something with inside double quotes
	return 0 if "$value" =~ /["'\$`\\]/;

	return 1;
} ## end sub valid_param_value

=head2 valid_setting_value

Returns 1 if a GRUB or loader.conf value can be written as a double
quoted value as is, without newlines, quotes, C<$>, C<`>, or C<\>, else 0.

    valid_setting_value(3);    # 1

=cut

sub valid_setting_value {
	my ($value) = @_;

	return ( defined($value) && !ref($value) && "$value" !~ /["'\$`\\\x00-\x1f\x7f]/ && length("$value") <= 4096 )
		? 1
		: 0;
}

=head2 parse_settings

Parses C<NAME=value> lines, as in C</etc/default/grub> or
C<loader.conf>, into a hash ref of names to values, quotes removed, the
last of a name winning, with C<$NAME> and C<${NAME}> of names set before
filled in, a name's own before it included. An unknown C<$NAME> or
C<${NAME}> is left as C<$NAME>. If a value has a command, C<`> or
C<$(>, or an unknown variable, it is still set, with what is known
filled in, and its name is put in C<_unknown>, a hash ref.

    parse_settings(qq{A="quiet"\nB="\$A splash"\n});    # { A => 'quiet', B => 'quiet splash', _unknown => {} }

=cut

sub parse_settings {
	my ($text) = @_;

	my %settings = ( _unknown => {} );
	foreach my $variable ( @{ System::InvAndConf::Boot::Inventory::Loader::parse_shell_vars( $text, all => 1 ) } ) {
		my $value   = $variable->{value};
		my $unknown = 0;
		$unknown = 1 if $value =~ /`|\$\(/;
		$value =~ s/\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?/
			exists( $settings{$1} ) ? $settings{$1} : do { $unknown = 1; '$' . $1 }/ge;
		$settings{ $variable->{name} } = $value;
		delete( $settings{_unknown}{ $variable->{name} } );
		$settings{_unknown}{ $variable->{name} } = 1 if $unknown;
	} ## end foreach my $variable ( @{ System::InvAndConf::Boot::Inventory::Loader::parse_shell_vars...})

	return \%settings;
} ## end sub parse_settings

=head2 edit_settings

Edits C<NAME=value> lines of a file's text, the rest left as is. A
C<NAME = value> line, as loader.conf allows, counts too. Each
name in C<set> has its last line replaced, or a line added at the end,
as C<NAME="value">. Each name in C<remove> has all its lines taken out.
Returns the new text.

    edit_settings( qq{GRUB_TIMEOUT=5\n}, set => { GRUB_TIMEOUT => 3 } );    # qq{GRUB_TIMEOUT="3"\n}

=cut

sub edit_settings {
	my ( $text, %opts ) = @_;

	my $set    = $opts{set} // {};
	my %remove = map { $_ => 1 } @{ $opts{remove} // [] };
	my @lines  = split( /\n/, $text // '', -1 );
	pop(@lines) if @lines && $lines[-1] eq '';

	my %last;
	foreach my $index ( 0 .. $#lines ) {
		next if $lines[$index] !~ /\A\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_.\-]*)\s*=/;
		$last{$1} = $index;
	}
	my @kept;
	foreach my $index ( 0 .. $#lines ) {
		my $line = $lines[$index];
		if ( $line =~ /\A\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_.\-]*)\s*=/ ) {
			my $name = $1;
			next if $remove{$name};
			if ( exists( $set->{$name} ) && $last{$name} == $index ) {
				$line = $name . '="' . $set->{$name} . '"';
			}
		}
		push( @kept, $line );
	} ## end foreach my $index ( 0 .. $#lines )
	foreach my $name ( sort( keys( %{$set} ) ) ) {
		push( @kept, $name . '="' . $set->{$name} . '"' ) if !exists( $last{$name} );
	}

	return join( '', map { $_ . "\n" } @kept );
} ## end sub edit_settings

=head2 edit_loader_conf

Edits the C<key value> lines of systemd-boot's C<loader.conf>, the rest
left as is. Each key in C<set> has its last line replaced, or a line
added at the end. Returns the new text.

    edit_loader_conf( qq{timeout 5\ndefault arch.conf\n}, set => { timeout => 3 } );    # qq{timeout 3\ndefault arch.conf\n}

=cut

sub edit_loader_conf {
	my ( $text, %opts ) = @_;

	my $set   = $opts{set} // {};
	my @lines = split( /\n/, $text // '', -1 );
	pop(@lines) if @lines && $lines[-1] eq '';

	my %last;
	foreach my $index ( 0 .. $#lines ) {
		next if $lines[$index] !~ /\A\s*([^#\s]\S*)/;
		$last{$1} = $index;
	}
	foreach my $name ( keys( %{$set} ) ) {
		$lines[ $last{$name} ] = $name . ' ' . $set->{$name} if exists( $last{$name} );
	}
	foreach my $name ( sort( keys( %{$set} ) ) ) {
		push( @lines, $name . ' ' . $set->{$name} ) if !exists( $last{$name} );
	}

	return join( '', map { $_ . "\n" } @lines );
} ## end sub edit_loader_conf

=head2 edit_entry_options

Sets the kernel params of a systemd-boot Type #1 entry, the first
C<options> line replaced and any others taken out, the rest left as is.
Returns the new text.

    edit_entry_options( qq{title A\noptions root=UUID=x\noptions quiet\n}, 'root=UUID=x quiet splash' );
    # qq{title A\noptions root=UUID=x quiet splash\n}

=cut

sub edit_entry_options {
	my ( $text, $options ) = @_;

	my @lines = split( /\n/, $text // '', -1 );
	pop(@lines) if @lines && $lines[-1] eq '';
	my @kept;
	my $placed = 0;
	foreach my $line (@lines) {
		if ( $line =~ /\A\s*options(?:\s|\z)/ ) {
			next if $placed++;
			$line = 'options ' . $options;
		}
		push( @kept, $line );
	}

	return join( '', map { $_ . "\n" } @kept );
} ## end sub edit_entry_options

=head2 mkconfig_command

Returns the command making C<grub.cfg> again, C<update-grub> if there,
else C<grub2-mkconfig> or C<grub-mkconfig> writing to whichever of
C</boot/grub2/grub.cfg> and C</boot/grub/grub.cfg> exists, or undef.

    mkconfig_command();    # [ 'update-grub' ]

=cut

sub mkconfig_command {
	return ['update-grub'] if defined( System::InvAndConf::Util::find_in_path('update-grub') );
	foreach my $pair ( [ 'grub2-mkconfig', '/boot/grub2/grub.cfg' ], [ 'grub-mkconfig', '/boot/grub/grub.cfg' ] ) {
		my ( $command, $output ) = @{$pair};
		next if !defined( System::InvAndConf::Util::find_in_path($command) );
		next if !-e System::InvAndConf::Util::root_path($output);
		return [ $command, '-o', $output ];
	}

	return undef;
} ## end sub mkconfig_command

=head2 edit_params

Works out a kernel command line with params set, flags added, and names
taken out. Returns a list of the new command line and the array ref of
names taken out, each param once, in the order they were.

Takes the command line, a hash ref of names to values to set, an array
ref of flags, an array ref of names to take out, and if true, the names
to set and flags are only taken out, not added, as for
C<GRUB_CMDLINE_LINUX>.

    edit_params( 'quiet splash mitigations=auto', { mitigations => 'off' }, ['nomodeset'], ['splash'] );
    # ( 'quiet mitigations=off nomodeset', ['splash'] )

=cut

sub edit_params {
	my ( $cmdline, $set, $flags, $absent, $only_take_out ) = @_;

	my %flag   = map { $_ => 1 } @{$flags};
	my %absent = map { $_ => 1 } @{$absent};
	my %placed;
	my @params;
	my @taken;
	foreach my $param ( grep { $_ ne '' } split( /\s+/, $cmdline // '' ) ) {
		my ($name) = split( /=/, $param, 2 );
		if ( $absent{$name} ) {
			push( @taken, $name );
			next;
		}
		if ( exists( $set->{$name} ) ) {
			next if $only_take_out || $placed{$name}++;
			push( @params, $name . '=' . $set->{$name} );
			next;
		}
		if ( $flag{$name} ) {
			next if $only_take_out || $placed{$name}++;
			push( @params, $name );
			next;
		}
		push( @params, $param );
	} ## end foreach my $param ( grep { $_ ne '' } split( /\s+/...))
	if ( !$only_take_out ) {
		foreach my $name ( sort( keys( %{$set} ) ) ) {
			push( @params, $name . '=' . $set->{$name} ) if !$placed{$name};
		}
		foreach my $name ( @{$flags} ) {
			push( @params, $name ) if !$placed{$name};
		}
	}

	return ( join( ' ', @params ), \@taken );
} ## end sub edit_params

# _plan_grub
#
# Plans the kernel params and GRUB settings of a config, for plan.
#
# Args...
#   - state :: The planning state hash ref, as plan makes it, of plan,
#     facts, opts, config, and steps, an array ref.
#   - config :: The config hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_grub( \%state, { kernel_params => { set => { mitigations => 'off' } } } );
sub _plan_grub {
	my ( $state, $config ) = @_;

	my $facts = $state->{facts};
	my $grub  = $facts->{grub} // {};
	if ( ( $facts->{loader} // '' ) ne 'grub' ) {
		System::InvAndConf::Steps::skip( $state->{plan}, 'grub', 'grub',
			'the boot loader is ' . ( $facts->{loader} // 'unknown' ) . ', only GRUB and systemd-boot are set up',
			1 );
		return;
	}
	if ( !defined( $grub->{text} ) ) {
		System::InvAndConf::Steps::skip( $state->{plan}, 'grub', $GRUB_FILE, 'not there', 1 );
		return;
	}

	my $current = parse_settings( $grub->{text} );
	my %set;

	# Changes others files read after it would undo.
	my $overridden = sub {
		my ($name) = @_;
		foreach my $path ( sort( keys( %{ $grub->{dropins} // {} } ) ) ) {
			return $path if exists( $grub->{dropins}{$path}{$name} );
		}
		return undef;
	};

	my $params = $config->{kernel_params};
	my @bls_args;
	my @bls_remove;
	if ( defined($params) ) {
		my $wanted_set = $params->{set}    // {};
		my $flags      = $params->{flags}  // [];
		my $absent     = $params->{absent} // [];
		my @unknown    = grep { $current->{_unknown}{$_} } qw(GRUB_CMDLINE_LINUX GRUB_CMDLINE_LINUX_DEFAULT);
		my ( $default, $taken_default )
			= edit_params( $current->{GRUB_CMDLINE_LINUX_DEFAULT}, $wanted_set, $flags, $absent );
		my ( $linux, $taken_linux )
			= edit_params( $current->{GRUB_CMDLINE_LINUX}, $wanted_set, $flags, $absent, 1 );

		# Anything set or taken away the host may not boot without.
		my %have = map { ( split( /=/, $_, 2 ) )[0] => $_ }
			grep { $_ ne '' }
			split( /\s+/,
				join( ' ', grep { defined } @{$current}{qw(GRUB_CMDLINE_LINUX GRUB_CMDLINE_LINUX_DEFAULT)} ) );
		my @boot_changes;
		foreach my $name ( grep { $BOOT_PARAMS{$_} } sort( keys( %{$wanted_set} ) ) ) {
			push( @boot_changes, $name ) if ( $have{$name} // '' ) ne $name . '=' . $wanted_set->{$name};
		}
		foreach my $name ( grep { $BOOT_PARAMS{$_} } @{$flags} ) {
			push( @boot_changes, $name ) if ( $have{$name} // '' ) ne $name;
		}
		foreach my $name ( grep { $BOOT_PARAMS{$_} } @{$absent} ) {
			push( @boot_changes, $name ) if exists( $have{$name} );
		}

		my %changed;
		$changed{GRUB_CMDLINE_LINUX_DEFAULT} = $default if $default ne ( $current->{GRUB_CMDLINE_LINUX_DEFAULT} // '' );
		$changed{GRUB_CMDLINE_LINUX}         = $linux   if $linux ne ( $current->{GRUB_CMDLINE_LINUX}           // '' );
		if (%changed) {
			my @overrides = grep { defined } map { $overridden->($_) } sort( keys(%changed) );
			if (@unknown) {
				System::InvAndConf::Steps::skip(
					$state->{plan}, 'kernel_param',
					join( ', ', @unknown ),
					'built from a command or a variable set elsewhere, so what it ends up as can not be told', 1
				);
			} elsif (@overrides) {
				System::InvAndConf::Steps::skip(
					$state->{plan}, 'kernel_param',
					join( ', ', sort( keys(%changed) ) ),
					'also set in ' . $overrides[0] . ', which is read after ' . $GRUB_FILE, 1
				);
			} elsif ( @boot_changes && !$state->{config}{allow_boot_params} ) {
				System::InvAndConf::Steps::skip(
					$state->{plan}, 'kernel_param',
					join( ', ', @boot_changes ),
					'can keep the host from booting, so changing it needs allow_boot_params', 1
				);
			} else {
				%set = ( %set, %changed );
			}
		} ## end if (%changed)

		# Boot loader spec entries hold the args of the kernels already there.
		# grubby --args replaces the value of a name already there, so only
		# what is new or taken out is given.
		if ( defined( $grub->{bls} ) && !grep { $_->{kind} eq 'kernel_param' } @{ $state->{plan}{skipped} } ) {
			my ( $bls_new, $bls_taken ) = edit_params( $grub->{bls}{args}, $wanted_set, $flags, $absent );
			my %old = map { $_ => 1 } grep { $_ ne '' } split( /\s+/, $grub->{bls}{args} );
			@bls_args   = grep { $_ ne '' && !$old{$_} } split( /\s+/, $bls_new );
			@bls_remove = @{$bls_taken};
		}
	} ## end if ( defined($params) )

	foreach my $name ( sort( keys( %{ $config->{grub} // {} } ) ) ) {
		my $value = '' . $config->{grub}{$name};
		next if defined( $current->{$name} ) && $current->{$name} eq $value;
		my $override = $overridden->($name);
		if ( defined($override) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'grub', $name,
				'also set in ' . $override . ', which is read after ' . $GRUB_FILE, 1 );
		} elsif ( $BOOT_GRUB_NAMES{$name} && !$state->{config}{allow_boot_params} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'grub', $name,
				'can keep the host from booting, so changing it needs allow_boot_params', 1 );
		} else {
			$set{$name} = $value;
		}
	} ## end foreach my $name ( sort( keys( %{ $config->{grub...}})))

	if (%set) {
		push(
			@{ $state->{steps} },
			map {
				+{
					%{$_},
					item    => 'grub',
					summary => 'set ' . join( ', ', sort( keys(%set) ) ) . ' in ' . $GRUB_FILE
				}
			} System::InvAndConf::Steps::file_step(
				path    => $GRUB_FILE,
				current => $grub->{text},
				content => edit_settings( $grub->{text}, set => \%set )
			)
		);
		if ( defined( $grub->{mkconfig} ) ) {
			push(
				@{ $state->{steps} },
				{
					name    => 'mkconfig',
					kind    => 'grub',
					item    => 'grub.cfg',
					summary => 'make grub.cfg again',
					command => $grub->{mkconfig},
					# with the edit, put back if this fails, so the next run tries again
					group => $GRUB_FILE,
					check => 1,
				}
			);
		} else {
			System::InvAndConf::Steps::skip( $state->{plan}, 'grub', 'grub.cfg',
				'no update-grub, grub2-mkconfig, or grub-mkconfig to make it again', 1 );
		}
	} ## end if (%set)
	if ( @bls_args || @bls_remove ) {
		my @command = ( 'grubby', '--update-kernel=ALL' );
		push( @command, '--args=' . join( ' ', @bls_args ) )          if @bls_args;
		push( @command, '--remove-args=' . join( ' ', @bls_remove ) ) if @bls_remove;
		push(
			@{ $state->{steps} },
			{
				name    => 'grubby',
				kind    => 'kernel_param',
				item    => 'grubby',
				summary => 'change the args of every kernel via grubby',
				command => \@command,
			}
		);
	} ## end if ( @bls_args || @bls_remove )

	return;
} ## end sub _plan_grub

# _plan_systemd_boot
#
# Plans the kernel params and loader.conf keys of a config for
# systemd-boot, for plan.
#
# Args...
#   - state :: The planning state hash ref.
#   - config :: The config hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_systemd_boot( \%state, { kernel_params => { flags => ['quiet'] }, systemd_boot => { timeout => 3 } } );
sub _plan_systemd_boot {
	my ( $state, $config ) = @_;

	my $facts = $state->{facts}{systemd_boot} // {};
	my $esp   = $facts->{esp};
	if ( !defined($esp) ) {
		System::InvAndConf::Steps::skip( $state->{plan}, 'systemd_boot', 'esp',
			'the EFI system partition was not found, is it mounted?', 1 );
		return;
	}

	my $params = $config->{kernel_params};
	if ( defined($params) ) {
		my $wanted_set = $params->{set}    // {};
		my $flags      = $params->{flags}  // [];
		my $absent     = $params->{absent} // [];

		# Entries of this install, if any say so, else all of them.
		my @entries = @{
			System::InvAndConf::Boot::Inventory::Loader::own_entries( $facts->{entries} // [],
				$facts->{machine_id} )
		};

		# The command line kernel-install uses, made from the booted one if
		# not there yet.
		my $cmdline_current = $facts->{kernel_cmdline};
		my $cmdline_was     = $cmdline_current;
		if ( !defined($cmdline_was) ) {
			$cmdline_was = join( ' ',
				grep { $_ ne '' && !/\A(?:BOOT_IMAGE|initrd)=/ } split( /\s+/, $facts->{proc_cmdline} // '' ) );
		}
		$cmdline_was =~ s/\A\s+|\s+\z//g;
		$cmdline_was =~ s/\s+/ /g;

		my @refused;
		if ( @{ $facts->{uki} // [] } ) {
			push(
				@refused,
				[
					join( ', ', @{ $facts->{uki} } ),
					'unified kernel images need rebuilding, and signing for Secure Boot, which is not done yet'
				]
			);
		} elsif ( !@entries ) {
			push( @refused, [ 'entries', 'no Type #1 entries in loader/entries' ] );
		}
		foreach my $entry (@entries) {
			push( @refused, [ $entry->{path}, 'no options line, so what it boots with can not be told' ] )
				if $entry->{text} !~ /^\s*options(?:\s|$)/m;
		}

		# Each command line, as it is and as wanted.
		my @cmdlines = ( { path => $KERNEL_CMDLINE_FILE, was => $cmdline_was, current => $cmdline_current } );
		foreach my $entry (@entries) {
			my $options = System::InvAndConf::Boot::Inventory::Loader::parse_entry( $entry->{text} )->{options};
			push( @cmdlines, { path => $entry->{path}, was => $options, current => $entry->{text}, entry => 1 } );
		}
		my %boot_changes;
		foreach my $cmdline (@cmdlines) {
			( $cmdline->{new} ) = edit_params( $cmdline->{was}, $wanted_set, $flags, $absent );
			my %have = map { ( split( /=/, $_, 2 ) )[0] => $_ } grep { $_ ne '' } split( /\s+/, $cmdline->{was} );
			foreach my $name ( grep { $BOOT_PARAMS{$_} } sort( keys( %{$wanted_set} ) ) ) {
				$boot_changes{$name} = 1 if ( $have{$name} // '' ) ne $name . '=' . $wanted_set->{$name};
			}
			foreach my $name ( grep { $BOOT_PARAMS{$_} } @{$flags} ) {
				$boot_changes{$name} = 1 if ( $have{$name} // '' ) ne $name;
			}
			foreach my $name ( grep { $BOOT_PARAMS{$_} } @{$absent} ) {
				$boot_changes{$name} = 1 if exists( $have{$name} );
			}
		} ## end foreach my $cmdline (@cmdlines)
		my @changed = grep { $_->{new} ne $_->{was} } @cmdlines;
		if ( @changed && %boot_changes && !$state->{config}{allow_boot_params} ) {
			push(
				@refused,
				[
					join( ', ', sort( keys(%boot_changes) ) ),
					'can keep the host from booting, so changing it needs allow_boot_params'
				]
			);
		}

		if (@refused) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'kernel_param', @{$_}, 1 ) foreach @refused;
		} elsif (@changed) {
			foreach my $cmdline (@cmdlines) {
				my $content
					= $cmdline->{entry}
					? edit_entry_options( $cmdline->{current}, $cmdline->{new} )
					: $cmdline->{new} . "\n";

				# Made only if something changes, as it is the same as the booted
				# one till then.
				next if !defined( $cmdline->{current} ) && $cmdline->{new} eq $cmdline->{was};
				push(
					@{ $state->{steps} },
					map {
						+{
							%{$_},
							item    => $cmdline->{path},
							summary => 'set the kernel params in ' . $cmdline->{path},
							( $cmdline->{entry} ? ( no_perms => 1 ) : () ),
						}
					} System::InvAndConf::Steps::file_step(
						path    => $cmdline->{path},
						current => $cmdline->{current},
						content => $content
					)
				);
			} ## end foreach my $cmdline (@cmdlines)
		} ## end elsif (@changed)
	} ## end if ( defined($params) )

	my $wanted      = $config->{systemd_boot} // {};
	my $loader_path = $esp . '/loader/loader.conf';
	my %current;
	foreach my $line ( split( /\n/, $facts->{loader_conf} // '' ) ) {
		$current{$1} = $2 if $line =~ /\A\s*([^#\s]\S*)\s*(.*?)\s*\z/;
	}
	my %set;
	foreach my $name ( sort( keys( %{$wanted} ) ) ) {
		my $value   = '' . $wanted->{$name};
		my $efi_var = $facts->{efi_vars}{$name};
		if ( defined($efi_var) && $SYSTEMD_BOOT_EFI_VARS{$name} ) {
			next if $efi_var eq $value;
			System::InvAndConf::Steps::skip( $state->{plan}, 'systemd_boot', $name,
				'set by ' . $SYSTEMD_BOOT_EFI_VARS{$name} . ', an EFI variable which wins over loader.conf', 1 );
			next;
		}
		next if defined( $current{$name} ) && $current{$name} eq $value;
		if ( $name eq 'editor' && $SYSTEMD_BOOT_TRUE{ lc($value) } && !$state->{config}{allow_boot_params} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'systemd_boot', $name,
				'lets anyone at the console change the kernel params, so turning it on needs allow_boot_params',
				1 );
			next;
		}
		$set{$name} = $value;
	} ## end foreach my $name ( sort( keys( %{$wanted} ) ) )
	if (%set) {
		push(
			@{ $state->{steps} },
			map {
				+{
					%{$_},
					item     => 'loader.conf',
					no_perms => 1,
					summary  => 'set ' . join( ', ', sort( keys(%set) ) ) . ' in ' . $loader_path
				}
			} System::InvAndConf::Steps::file_step(
				path    => $loader_path,
				current => $facts->{loader_conf},
				content => edit_loader_conf( $facts->{loader_conf}, set => \%set )
			)
		);
	} ## end if (%set)

	return;
} ## end sub _plan_systemd_boot

# _plan_loader
#
# Plans the loader.conf names of a config, for plan.
#
# Args...
#   - state :: The planning state hash ref.
#   - loader :: The config's loader hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_loader( \%state, { set => { autoboot_delay => 3 } } );
sub _plan_loader {
	my ( $state, $loader ) = @_;

	my $conf = $state->{facts}{loader_conf} // {};
	# The kernel unit, planned and applied first, may edit it for its
	# modules, so this edit starts from what that one leaves.
	my $kernel_plan = ( $state->{opts}{planned} // {} )->{kernel} // {};
	foreach my $kernel_step ( @{ $kernel_plan->{steps} // [] }, @{ $kernel_plan->{not_run} // [] } ) {
		next if ( $kernel_step->{path} // '' ) ne $LOADER_FILE || defined( $kernel_step->{root} );
		next if !defined( $kernel_step->{content} );
		$conf = { %{$conf}, text => $kernel_step->{content} };
	}
	my $current = parse_settings( $conf->{text} );
	my %set;
	my @remove;
	my $refused = sub {
		my ($name) = @_;
		foreach my $path ( sort( keys( %{ $conf->{dropins} // {} } ) ) ) {
			if ( exists( $conf->{dropins}{$path}{$name} ) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'loader', $name,
					'also set in ' . $path . ', which is read after ' . $LOADER_FILE, 1 );
				return 1;
			}
		}
		if ( $BOOT_LOADER_NAMES{$name} && !$state->{config}{allow_boot_params} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'loader', $name,
				'can keep the host from booting, so changing it needs allow_boot_params', 1 );
			return 1;
		}
		return 0;
	}; ## end $refused = sub
	foreach my $name ( sort( keys( %{ $loader->{set} // {} } ) ) ) {
		my $value = '' . $loader->{set}{$name};
		next if defined( $current->{$name} ) && $current->{$name} eq $value;
		next if $refused->($name);
		$set{$name} = $value;
	}
	foreach my $name ( @{ $loader->{absent} // [] } ) {
		next if !exists( $current->{$name} );
		next if $refused->($name);
		push( @remove, $name );
	}
	return if !%set && !@remove;

	my @what = ( ( map { 'set ' . $_ } sort( keys(%set) ) ), ( map { 'remove ' . $_ } @remove ) );
	push(
		@{ $state->{steps} },
		map { +{ %{$_}, item => 'loader', summary => join( ', ', @what ) . ' in ' . $LOADER_FILE } }
			System::InvAndConf::Steps::file_step(
				path    => $LOADER_FILE,
				current => $conf->{text},
				content => edit_settings( $conf->{text}, set => \%set, remove => \@remove )
			)
	);

	return;
} ## end sub _plan_loader

1;
