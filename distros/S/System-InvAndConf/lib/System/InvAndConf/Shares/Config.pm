package System::InvAndConf::Shares::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                         qw(-no_match_vars);
use File::Basename                  qw(dirname);
use System::InvAndConf::Steps       qw();
use System::InvAndConf::Util        qw();
use System::InvAndConf::Shares::NFS qw();
use System::InvAndConf::Shares::SMB qw();

=head1 NAME

System::InvAndConf::Shares::Config - setting NFS exports and Samba shares up

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Samba options never taken, as they would pull in files this can not
# see, or are set another way.
our %SMB_REFUSED_OPTIONS = (
	include       => 'is not taken, as it pulls in files that are not managed',
	'config file' => 'is not taken, as it pulls in files that are not managed'
);

# Output of testparm saying the config is not right, though it may still
# exit 0.
our $TESTPARM_ERRORS
	= qr/Unknown parameter encountered|Ignoring unknown parameter|Error loading services|badly formed/i;

=head1 SYNOPSIS

    use System::InvAndConf::Shares::Config;

    my @errors = System::InvAndConf::Shares::Config->check_config($config);
    my $plan   = System::InvAndConf::Shares::Config->plan(
        config => {
            nfs => { '/srv/data' => { clients => { '10.0.0.0/24' => [ 'rw', 'sync', 'no_subtree_check' ] } } },
            smb => { data => { path => '/srv/data', options => { 'read only' => 'no', 'valid users' => '@staff' } } },
        },
    );
    my $result = System::InvAndConf::Shares::Config->apply($plan);

=head1 DESCRIPTION

Sets NFS exports and Samba shares up as a config says, in two steps, so
what will be done can be looked at or logged first:

- L</plan> :: Works out the steps from what is there now. Nothing is
changed.

- L</apply> :: Does them.

What is managed, the block in C</etc/exports> and the shares file, is
written as exactly what C<nfs> and C<smb> list, one not listed taken
out, so a config with C<smb_global> but not C<smb> empties the shares
file. A config with neither C<nfs> nor C<smb>, only C<absent>, leaves
them as they are. C<absent> only takes out what is outside them. With
C<whole_nfs> or C<whole_smb>, the config is all there is.

=head2 NFS

The exports go in a marked block in C</etc/exports>, the rest of it left
alone. With C<whole_nfs>, all of C</etc/exports> is written. Other
exports files, Linux's C</etc/exports.d> and those given in FreeBSD's
C<mountd_flags>, are never edited, but a path and client one of them
also exports is refused, as is one in C</etc/exports> outside the block
without C<whole_nfs>.

On FreeBSD, a host may only be on one line per filesystem, so clients
given the same options on paths of one filesystem go on one line, such
as C</usr /usr/local -maproot=0:10 friends>, and a client given
different options on paths of one filesystem is refused. Hosts with the
same options share a line, and each network gets its own.

Linux runs C<exportfs -ra> after, and if it fails, C</etc/exports> is put
back as it was and exported again. FreeBSD reloads mountd, if running,
then checks C<showmount -e> lists each path, as mountd only logs what it
did not like. If that check fails, C</etc/exports> is put back and
mountd reloaded again. A failed mountd reload puts nothing back, but the
check after it is not run.

=head2 Samba

Shares go in C<NAME-shares.conf>, NAME being
L<System::InvAndConf::Util/tool_name>, next to C<smb.conf>, which
gets an C<include> line for it at the end. A share also defined in
C<smb.conf> or a file it includes is refused. With C<whole_smb>, the
shares in C<smb.conf> are removed, C<[homes]> and C<[printers]>
included, so list those to keep them, and a share in another included
file is refused. Usershares are left alone.

C<smb_global> settings are set in C<smb.conf>'s C<[global]> a setting
at a time, the rest left alone. One a file it includes also sets is
refused.

C<testparm -s> checks the config after, and if it finds an error, both
files are put back as they were. smbd, if running, is then told to
reload via C<smbcontrol smbd reload-config>.

Commands are run without a shell, with C<LC_ALL=C> and a PATH including
the sbin dirs. Files are written via
L<System::InvAndConf::Steps/apply_file_step>, to a temp file renamed
into place, an edit checked to still be what the plan was made from.
Anything but a dry-run plan needs root. Paths go through
L<System::InvAndConf::Util/root_path>, for tests.

=head2 Config

A hash ref of...

- nfs :: Paths to hash refs of C<clients>, clients to array refs of
options without a C<->, in the host OS's syntax, such as C<rw> and
C<no_root_squash> for Linux or C<maproot=root> and C<alldirs> for
FreeBSD. A client is a host, a Linux C<@netgroup> or wildcard, a network
as CIDR, or C<*> for anyone. On FreeBSD, C<V4:> sets the NFSv4 root,
with C<path> as well.

- smb :: Share names to hash refs of C<path>, needed except for C<homes>
and C<printers>, and C<options>, Samba options to values, such as
C<< 'read only' => 'no' >>. True and false are written as C<yes> and
C<no>.

- smb_global :: C<[global]> settings to values. Without C<smb>, the
shares file is emptied, see L</DESCRIPTION>.

- absent :: A hash ref of C<nfs>, an array ref of paths, and C<smb>, an
array ref of share names, taken out of C</etc/exports> outside the block
and out of C<smb.conf>. What is managed is never touched by it, one
only there noted and left as it is. To take one out of what is managed,
leave it out of C<nfs> or C<smb>.

- whole_nfs :: True if the config is every export. Needs C<nfs>, even if
empty, so removing them all is never an accident.

- whole_smb :: True if the config is every share, as for C<whole_nfs>.

=head2 Refused

These are skipped and fail the plan...

- A path or client also exported, or a share also defined, in a file
not edited, or outside what is managed without C<whole_nfs> or
C<whole_smb>.

- On FreeBSD, a client given different options on paths of one
filesystem, C<@> netgroups, wildcards, and C<network> or C<mask> as
options.

- On Linux, an option with parens, as the client's options are put in
parens, and C<V4:>, as Linux sets the NFSv4 root via C<fsid=0>.

- A path that is not there, unless the C<zfs> or C<mounts> config unit makes it
in the same run, see L<System::InvAndConf/Config units>, or a ZFS
dataset with C<sharenfs> or C<sharesmb> on, as
L<System::InvAndConf::Storage::Config::ZFS> sets those. As its filesystem may just not be mounted, a
path not there that is exported or shared now is left as it is rather
than dropped.

- NFS on Linux without C<exportfs>, on FreeBSD where C<mountd_flags>
does not have mountd read C</etc/exports>, and Samba without
C<testparm> or C<smb.conf>.

- A C<smb_global> setting an included file also sets.

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine. What depends on the OS is checked by L</plan>.

    my @errors = System::InvAndConf::Shares::Config->check_config( { nfs => { 'srv' => { clients => { '*' => ['ro'] } } } } );
    # ( 'nfs path "srv" is not an absolute path without whitespace, quotes, \, or #' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors;
	push( @errors,
		System::InvAndConf::Util::unknown_keys( $config, undef, qw(nfs smb smb_global absent whole_nfs whole_smb) )
	);
	foreach my $whole (qw(nfs smb)) {
		my $value = $config->{ 'whole_' . $whole };
		next if !defined($value);
		if ( !System::InvAndConf::Util::is_flag($value) ) {
			push( @errors, 'whole_' . $whole . ' is not true or false' );
		} elsif ( $value && !exists( $config->{$whole} ) ) {
			push( @errors,
				'whole_' . $whole . ' needs ' . $whole . ', even if empty, as it removes what is not listed' );
		}
	} ## end foreach my $whole (qw(nfs smb))

	my $absent = $config->{absent} // {};
	if ( ref($absent) ne 'HASH' ) {
		push( @errors, 'absent is not a hash of nfs and smb' );
		$absent = {};
	}
	push( @errors, System::InvAndConf::Util::unknown_keys( $absent, 'absent', qw(nfs smb) ) );
	foreach my $key (qw(nfs smb)) {
		next if !defined( $absent->{$key} ) || ref( $absent->{$key} ) eq 'ARRAY';
		push( @errors, 'absent ' . $key . ' is not an array' );
		$absent->{$key} = [];
	}

	if ( defined( $config->{nfs} ) ) {
		if ( ref( $config->{nfs} ) ne 'HASH' ) {
			push( @errors, 'nfs is not a hash of paths' );
		} else {
			foreach my $name ( sort( keys( %{ $config->{nfs} } ) ) ) {
				push( @errors, _check_export( $name, $config->{nfs}{$name} ) );
			}
		}
	}
	foreach my $name ( @{ $absent->{nfs} // [] } ) {
		if ( !valid_path($name) ) {
			push( @errors, 'absent nfs path "' . ( $name // '' ) . '" is not valid' );
		} elsif ( ref( $config->{nfs} ) eq 'HASH' && exists( $config->{nfs}{$name} ) ) {
			push( @errors, 'nfs ' . $name . ' is both listed and absent' );
		}
	}

	if ( defined( $config->{smb} ) ) {
		if ( ref( $config->{smb} ) ne 'HASH' ) {
			push( @errors, 'smb is not a hash of share names' );
		} else {
			foreach my $name ( sort( keys( %{ $config->{smb} } ) ) ) {
				push( @errors, _check_share( $name, $config->{smb}{$name} ) );
			}
		}
	}
	my %listed = map { lc($_) => 1 } ( ref( $config->{smb} ) eq 'HASH' ? keys( %{ $config->{smb} } ) : () );
	foreach my $name ( @{ $absent->{smb} // [] } ) {
		if ( !valid_share_name($name) ) {
			push( @errors, 'absent smb share "' . ( $name // '' ) . '" is not valid' );
		} elsif ( $listed{ lc($name) } ) {
			push( @errors, 'smb ' . $name . ' is both listed and absent' );
		}
	}

	if ( defined( $config->{smb_global} ) ) {
		if ( ref( $config->{smb_global} ) ne 'HASH' ) {
			push( @errors, 'smb_global is not a hash of settings to values' );
		} else {
			foreach my $name ( sort( keys( %{ $config->{smb_global} } ) ) ) {
				push( @errors, _check_smb_option( 'smb_global', $name, $config->{smb_global}{$name} ) );
			}
		}
	}

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Returns a hash ref of C<os>, C<root>, true
if running as root, and C<nfs> and C<smb>, each only there if the config
has that protocol in it.

C<nfs> is a hash ref of...

- exports :: The text of C</etc/exports>, or undef.

- others :: The other exports files read, to their text.

- read_by_mountd :: 0 if FreeBSD's C<mountd_flags> leave
C</etc/exports> out.

- exportfs :: 1 if it is there.

- mountd_running :: 1 if mountd runs.

- filesystems :: Paths to the mount point they are on.

- exists :: Paths to 1 if a dir.

- zfs :: Mount points with C<sharenfs> on, to their dataset.

C<smb> is a hash ref of C<installed>, 1 if testparm is there,
C<conf_path>, C<conf>, its text, or undef, C<include_path>, C<include>,
its text, or undef, C<includes>, the other files smb.conf includes to
their text, C<exists>, C<zfs>, as for C<nfs> but C<sharesmb>, and
C<running>, 1 if smbd answers.

Takes C<os>, as C<$OSNAME>, defaulting to this system's, and C<config>,
for the paths to look at.

    my $facts = System::InvAndConf::Shares::Config->facts( config => $config );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $os     = $opts{os} // $OSNAME;
	my $config = ref( $opts{config} ) eq 'HASH' ? $opts{config} : {};
	my %facts  = ( os => $os, root => ( $EUID == 0 ? 1 : 0 ) );

	if ( _wants_nfs($config) ) {
		my %nfs = (
			exports        => System::InvAndConf::Util::read_raw($System::InvAndConf::Shares::NFS::EXPORTS_FILE),
			others         => {},
			read_by_mountd => 1,
			exportfs       => ( defined( System::InvAndConf::Util::find_in_path('exportfs') ) ? 1 : 0 ),
			mountd_running => 0,
			filesystems    => {},
			exists         => {},
			zfs            => {},
		);
		foreach my $path ( System::InvAndConf::Shares::NFS::exports_files($os) ) {
			next if $path eq $System::InvAndConf::Shares::NFS::EXPORTS_FILE;
			my $text = System::InvAndConf::Util::read_raw($path);
			$nfs{others}{$path} = $text if defined($text);
		}
		if ( $os eq 'freebsd' ) {
			my @files = System::InvAndConf::Shares::NFS::mountd_files();
			$nfs{read_by_mountd}
				= ( !@files || grep { $_ eq $System::InvAndConf::Shares::NFS::EXPORTS_FILE } @files ) ? 1 : 0;
			my ( undef, $exit ) = System::InvAndConf::Util::run_command_status( 'service', 'mountd', 'status' );
			$nfs{mountd_running} = ( defined($exit) && $exit == 0 ) ? 1 : 0;
		}
		my @paths = grep { m{\A/} } keys( %{ $config->{nfs} // {} } );
		foreach my $text ( grep { defined } $nfs{exports}, values( %{ $nfs{others} } ) ) {
			my $parsed
				= $os eq 'freebsd'
				? System::InvAndConf::Shares::NFS::parse_freebsd_exports($text)
				: System::InvAndConf::Shares::NFS::parse_linux_exports($text);
			push( @paths, map { @{ $_->{dirs} } } grep { !$_->{v4} } @{ $parsed->{lines} } );
		}
		foreach my $path (@paths) {
			$nfs{filesystems}{$path} //= System::InvAndConf::Shares::NFS::filesystem_of($path);
			$nfs{exists}{$path} = 1 if -d System::InvAndConf::Util::root_path($path);
		}
		foreach my $line ( @{ System::InvAndConf::Shares::NFS::zfs_exports($os) } ) {
			$nfs{zfs}{ $line->{dirs}[0] } = $line->{dataset};
		}
		$facts{nfs} = \%nfs;
	} ## end if ( _wants_nfs($config) )

	if ( _wants_smb($config) ) {
		my $conf_path = System::InvAndConf::Shares::SMB::config_file($os);
		my %smb       = (
			installed    => ( defined( System::InvAndConf::Util::find_in_path('testparm') ) ? 1 : 0 ),
			conf_path    => $conf_path,
			conf         => System::InvAndConf::Util::read_raw($conf_path),
			include_path => dirname($conf_path) . '/' . System::InvAndConf::Util::tool_name() . '-shares.conf',
			include      => undef,
			includes     => {},
			exists       => {},
			zfs          => {},
			running      => 0,
		);
		$smb{include} = System::InvAndConf::Util::read_raw( $smb{include_path} );
		foreach my $line ( split( /\n/, $smb{conf} // '' ) ) {
			next if $line !~ /\A\s*include\s*=\s*(\S.*?)\s*\z/i;
			my $path = $1;
			next if $path eq $smb{include_path} || $path =~ /%/;
			$smb{includes}{$path} = System::InvAndConf::Util::read_raw($path) // '';
		}
		foreach my $share ( values( %{ $config->{smb} // {} } ) ) {
			my $path = ref($share) eq 'HASH' ? $share->{path} : undef;
			$smb{exists}{$path} = 1 if defined($path) && -d System::InvAndConf::Util::root_path($path);
		}
		if ( $os ne 'freebsd' && defined( System::InvAndConf::Util::find_in_path('zfs') ) ) {
			my $output = System::InvAndConf::Util::run_command( 'zfs', 'get', '-H', '-o', 'name,property,value', '-t',
				'filesystem', 'sharesmb,mountpoint' );
			my %datasets;
			foreach my $raw ( split( /\n/, $output // '' ) ) {
				my ( $dataset, $property, $value ) = split( /\t/, $raw );
				$datasets{$dataset}{$property} = $value if defined($value);
			}
			foreach my $dataset ( keys(%datasets) ) {
				my $sharesmb = $datasets{$dataset}{sharesmb} // 'off';
				next if $sharesmb eq 'off' || $sharesmb eq '-';
				$smb{zfs}{ $datasets{$dataset}{mountpoint} // '' } = $dataset;
			}
		} ## end if ( $os ne 'freebsd' && defined( System::InvAndConf::Util::find_in_path...))
		if ( defined( System::InvAndConf::Util::find_in_path('smbcontrol') ) ) {
			my ( undef, $exit ) = System::InvAndConf::Util::run_command_status( 'smbcontrol', 'smbd', 'ping' );
			$smb{running} = ( defined($exit) && $exit == 0 ) ? 1 : 0;
		}
		$facts{smb} = \%smb;
	} ## end if ( _wants_smb($config) )

	return \%facts;
} ## end sub facts

=head2 plan

Works out how to set the shares up as a config says. Nothing is changed.
Dies saying why if it can not be done at all, such as a config that is
not valid.

- config :: See L</Config>. Required.

- dry_run :: Only say what would be done. The steps are put in
C<not_run>. Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given.

- the options of L</facts> :: Such as C<os>. Used to find the facts when
C<facts> is not given.

Returns a hash ref of...

- dry_run :: As given.

- skipped :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is C<nfs> or C<smb>.

- steps :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> and C<group> are both C<nfs> or C<smb>. Files
are C<write> or C<edit> steps. A command may also have...

=over 4

- check :: 1 if the group's files are put back should it fail.

- rerun :: A command run after putting them back.

- expect :: Paths C<showmount -e> must list.

- fail_pattern :: Output meaning it failed.

=back

See L<System::InvAndConf::Steps/apply> for how these are used.

- not_run :: For a dry run, the steps.

    # on Linux, with Samba running and no /srv/gone
    my $plan = System::InvAndConf::Shares::Config->plan(
        config => { smb_global => { workgroup => 'HOME' }, smb => { gone => { path => '/srv/gone' } } } );
    # { dry_run => 0, not_run => [],
    #   skipped => [ { kind => 'smb', name => 'gone', why => '/srv/gone is not a dir', fail => 1 } ],
    #   steps => [ { name => 'edit', kind => 'smb', group => 'smb', item => '/etc/samba/smb.conf',
    #                summary => 'edit /etc/samba/smb.conf', path => '/etc/samba/smb.conf',
    #                content => "[global]\n\tworkgroup = HOME\n...", original => "[global]\n\tworkgroup = X\n..." },
    #              { name => 'check', kind => 'smb', group => 'smb', item => 'testparm',
    #                summary => 'check the config via testparm', command => [ 'testparm', '-s', '/etc/samba/smb.conf' ],
    #                env => { ... }, check => 1, fail_pattern => qr/.../ },
    #              { name => 'reload', kind => 'smb', group => 'smb', item => 'smbd', summary => 'reload smbd',
    #                command => [ 'smbcontrol', 'smbd', 'reload-config' ], env => { ... } } ] }

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'share', %opts );
	my $config = $opts{config};
	my %state  = ( plan => $plan, facts => $facts, opts => \%opts, steps => [], made => {} );
	# Dirs the zfs and mounts units, applied first, make in this run, each
	# its own filesystem, so a share on one is not refused.
	my $planned = $opts{planned} // {};
	my @earlier_steps
		= map { @{ $_->{steps} // [] }, @{ $_->{not_run} // [] } } grep { defined } @{$planned}{qw(zfs mounts)};
	foreach my $step (@earlier_steps) {
		if ( $step->{name} eq 'create' && defined( $step->{mountpoint} ) ) {
			$state{made}{ $step->{mountpoint} } = 1;
		} elsif ( $step->{name} eq 'mount' && defined( $step->{item} ) && $step->{item} =~ m{\A/} ) {
			$state{made}{ $step->{item} } = 1;
		}
	}
	_plan_nfs( \%state, $config ) if _wants_nfs($config);
	_plan_smb( \%state, $config ) if _wants_smb($config);
	System::InvAndConf::Steps::add_steps( $plan, @{ $state{steps} } );

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. C<nfs> and C<smb> are each a
group, so a failure stops only the rest of its own. A C<check> step
failing puts the files of its group back and runs its C<rerun>.

    my $result = System::InvAndConf::Shares::Config->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head1 FUNCTIONS

=head2 valid_path

Returns 1 if a path is absolute, without whitespace, quotes, C<\>, C<#>,
control characters, or C<..>, else 0.

    valid_path('/srv/data');    # 1

=cut

sub valid_path {
	my ($path) = @_;

	return 0 if !defined($path) || ref($path);
	return 0 if $path !~ m{\A/[^\s"'\\#\x00-\x1f\x7f]{0,1023}\z};
	return 0 if $path =~ m{(?:\A|/)\.\.(?:/|\z)};

	return 1;
}

=head2 valid_client

Returns 1 if an NFS client is C<*>, a host, a C<@netgroup>, a wildcard,
or an address with a CIDR prefix, else 0. A dotted netmask is not taken,
as CIDR is what the inventory reports. Nor is one starting with C<->,
as C</etc/exports> would read it as options, exporting to anyone.

    valid_client('10.0.0.0/24');    # 1

=cut

sub valid_client {
	my ($client) = @_;

	# never - first, even after the @ of a netgroup
	return (   defined($client)
			&& !ref($client)
			&& $client =~ m{\A(?:\*|@?[A-Za-z0-9_.*?:][A-Za-z0-9_.*?:\-]{0,252}(?:/[0-9]{1,3})?)\z} )
		? 1
		: 0;
} ## end sub valid_client

=head2 valid_option

Returns 1 if an NFS option is letters, digits, and C<_.:=/@+->, not
starting with C<->, else 0.

    valid_option('maproot=0:10');    # 1

=cut

sub valid_option {
	my ($option) = @_;

	return ( defined($option) && !ref($option) && $option =~ m{\A[A-Za-z0-9_.:=/@+][A-Za-z0-9_.:=/@+\-]{0,255}\z} )
		? 1
		: 0;
}

=head2 valid_share_name

Returns 1 if a Samba share name is 1 to 80 characters, without
C<< []\/:*?"<>|=+;, >>, control characters, or leading or trailing
spaces, and is not C<global>, else 0.

    valid_share_name('data');    # 1

=cut

sub valid_share_name {
	my ($name) = @_;

	return 0 if !defined($name) || ref($name);
	return 0 if $name !~ m{\A[^\[\]\\/:*?"<>|=+;,\x00-\x1f\x7f]{1,80}\z};
	return 0 if $name =~ /\A\s|\s\z/ || lc($name) eq 'global';

	return 1;
}

=head2 smb_value

Returns a Samba value as written, true and false as C<yes> and C<no>.

    smb_value( JSON::true );    # 'yes'

=cut

sub smb_value {
	my ($value) = @_;

	return ( $value ? 'yes' : 'no' ) if System::InvAndConf::Util::is_bool($value);

	return '' . $value;
}

=head2 exports_block

Returns the marked block of exports lines, each line ending in a
newline.

    exports_block( [ '/srv 10.0.0.0/24(rw)' ] );

=cut

sub exports_block {
	my ($lines) = @_;

	my ( $begin_mark, $end_mark ) = System::InvAndConf::Util::block_marks('exports');

	return join( '', map { $_ . "\n" } $begin_mark, @{$lines}, $end_mark );
}

=head2 split_block

Splits an exports file's text into what is before the marked block, the
block, or undef if there is none, and what is after.

    my ( $before, $block, $after ) = split_block($text);

=cut

sub split_block {
	my ($text) = @_;

	$text //= '';
	my ( $begin_mark, $end_mark ) = System::InvAndConf::Util::block_marks('exports');
	my $begin = index( $text, $begin_mark . "\n" );
	return ( $text, undef, '' ) if $begin < 0 || ( $begin > 0 && substr( $text, $begin - 1, 1 ) ne "\n" );
	my $end = index( $text, "\n" . $end_mark, $begin );
	return ( $text, undef, '' ) if $end < 0;
	$end += length( "\n" . $end_mark );
	$end++ if substr( $text, $end, 1 ) eq "\n";

	return ( substr( $text, 0, $begin ), substr( $text, $begin, $end - $begin ), substr( $text, $end ) );
} ## end sub split_block

=head2 remove_exports

Takes paths out of an exports file's text, the rest left as is. On Linux
the lines for a path are dropped. On FreeBSD a path is taken off each
line listing it, and a line left without paths is dropped. Returns the
new text.

    remove_exports( "/a host\n/b host\n", 'linux', ['/a'] );    # "/b host\n"

=cut

sub remove_exports {
	my ( $text, $os, $paths ) = @_;

	my %remove   = map { $_ => 1 } @{$paths};
	my @physical = split( /\n/, $text // '', -1 );
	pop(@physical) if @physical && $physical[-1] eq '';
	my %replace;
	foreach my $logical ( @{ System::InvAndConf::Shares::NFS::logical_lines($text) } ) {
		my ( $first, $last ) = ( $logical->{line} - 1, $logical->{last} - 1 );
		if ( $os eq 'freebsd' ) {
			my $line = System::InvAndConf::Shares::NFS::parse_freebsd_line( $logical->{text} );
			next if $line->{v4} || !grep { $remove{$_} } @{ $line->{dirs} };
			my @kept  = grep { !$remove{$_} } @{ $line->{dirs} };
			my @words = grep { $_ ne '' } split( /\s+/, $logical->{text} );
			shift(@words) while @words && $words[0] =~ m{\A/};
			$replace{$first} = @kept ? join( ' ', @kept, @words ) : undef;
		} else {
			my $parsed = System::InvAndConf::Shares::NFS::parse_linux_exports( $logical->{text} );
			my $line   = $parsed->{lines}[0];
			next if !defined($line) || !$remove{ $line->{dirs}[0] };
			$replace{$first} = undef;
		}
		$replace{$_} = undef foreach ( $first + 1 .. $last );
	} ## end foreach my $logical ( @{ System::InvAndConf::Shares::NFS::logical_lines...})

	my @kept;
	foreach my $index ( 0 .. $#physical ) {
		if ( exists( $replace{$index} ) ) {
			push( @kept, $replace{$index} ) if defined( $replace{$index} );
			next;
		}
		push( @kept, $physical[$index] );
	}

	return join( '', map { $_ . "\n" } @kept );
} ## end sub remove_exports

=head2 linux_lines

Returns the exports lines for Linux, one per path, sorted, each client
with its options in parens, C<*> last.

    linux_lines( { '/srv' => { clients => { 'host' => ['rw'], '*' => ['ro'] } } } );    # ( '/srv host(rw) *(ro)' )

=cut

sub linux_lines {
	my ($exports) = @_;

	my @lines;
	foreach my $path ( sort( keys( %{$exports} ) ) ) {
		my $clients = $exports->{$path}{clients};
		my @words;
		foreach my $client ( sort { ( $a eq '*' ) <=> ( $b eq '*' ) || $a cmp $b } keys( %{$clients} ) ) {
			my @options = @{ $clients->{$client} };
			push( @words, $client . ( @options ? '(' . join( ',', @options ) . ')' : '' ) );
		}
		push( @lines, join( ' ', $path, @words ) );
	}

	return @lines;
} ## end sub linux_lines

=head2 freebsd_lines

Works out the exports lines for FreeBSD. Clients of paths on one
filesystem with the same options go on one line listing those paths,
hosts with the same options and paths share a line, each network gets
its own, and C<*> is a line without hosts.

Takes the exports, as in L</Config>, and a hash ref of paths to their
filesystem. Returns a hash ref of C<lines>, and C<refused>, an array ref
of hash refs of C<name>, the path, C<client>, and C<why>, for clients
given different options on paths of one filesystem.

    freebsd_lines( { '/usr' => { clients => { friends => ['maproot=0:10'] } },
        '/usr/local' => { clients => { friends => ['maproot=0:10'] } } }, { '/usr' => '/usr', '/usr/local' => '/usr' } );
    # { lines => [ '/usr /usr/local -maproot=0:10 friends' ], refused => [] }

=cut

sub freebsd_lines {
	my ( $exports, $filesystems ) = @_;

	my %result = ( lines => [], refused => [] );

	# Filesystem, then client, to options to the paths given them.
	my %by_filesystem;
	foreach my $name ( sort( keys( %{$exports} ) ) ) {
		my $is_v4      = $name eq 'V4:';
		my $path       = $is_v4 ? $exports->{$name}{path} : $name;
		my $filesystem = $is_v4 ? 'V4:'                   : ( $filesystems->{$path} // $path );
		foreach my $client ( sort( keys( %{ $exports->{$name}{clients} } ) ) ) {
			my $options = join( ' ', map { '-' . $_ } @{ $exports->{$name}{clients}{$client} } );
			push( @{ $by_filesystem{$filesystem}{$client}{$options} }, $path );
		}
	}

	my @lines;
	foreach my $filesystem ( sort( keys(%by_filesystem) ) ) {
		my %hosts_of;
		foreach my $client ( sort( keys( %{ $by_filesystem{$filesystem} } ) ) ) {
			my $by_options = $by_filesystem{$filesystem}{$client};
			if ( keys( %{$by_options} ) > 1 ) {
				my @paths = sort( map { @{$_} } values( %{$by_options} ) );
				foreach my $path (@paths) {
					push(
						@{ $result{refused} },
						{
							name   => $path,
							client => $client,
							why    => 'has different options for '
								. join( ' and ', @paths )
								. ', which are on one filesystem, and FreeBSD allows a host once per filesystem',
						}
					);
				} ## end foreach my $path (@paths)
				next;
			} ## end if ( keys( %{$by_options} ) > 1 )
			my ($options) = keys( %{$by_options} );
			my $dirs      = join( ' ', sort( @{ $by_options->{$options} } ) );
			my $prefix    = ( $filesystem eq 'V4:' ? 'V4: ' : '' ) . $dirs . ( $options ne '' ? ' ' . $options : '' );
			if ( $client eq '*' ) {
				push( @lines, $prefix );
			} elsif ( System::InvAndConf::Shares::NFS::client_kind($client) eq 'network' ) {
				push( @lines, $prefix . ' -network ' . $client );
			} else {
				push( @{ $hosts_of{$prefix} }, $client );
			}
		} ## end foreach my $client ( sort( keys( %{ $by_filesystem...})))
		push( @lines, map { $_ . ' ' . join( ' ', @{ $hosts_of{$_} } ) } keys(%hosts_of) );
	} ## end foreach my $filesystem ( sort( keys(%by_filesystem...)))
	$result{lines} = [ sort { ( $a =~ /\AV4:/ ) <=> ( $b =~ /\AV4:/ ) || $a cmp $b } @lines ];

	return \%result;
} ## end sub freebsd_lines

=head2 smb_sections

Parses Samba config text into an array ref of hash refs of C<name>, the
section, undef for lines before the first, and C<lines>, an array ref of
its lines, the header included, for editing it in place.

    smb_sections("[global]\n\tworkgroup = HOME\n");
    # [ { name => undef, lines => [] }, { name => 'global', lines => [ '[global]', "\tworkgroup = HOME" ] } ]

=cut

sub smb_sections {
	my ($text) = @_;

	my @sections = ( { name => undef, lines => [] } );
	my @lines    = split( /\n/, $text // '', -1 );
	pop(@lines) if @lines && $lines[-1] eq '';
	foreach my $line (@lines) {
		if ( $line =~ /\A\s*\[([^\]]+)\]\s*\z/ ) {
			push( @sections, { name => $1, lines => [$line] } );
			next;
		}
		push( @{ $sections[-1]{lines} }, $line );
	}

	return \@sections;
} ## end sub smb_sections

=head2 edit_smb_conf

Edits smb.conf's text. Takes the text and...

- remove :: Array ref of share names whose sections are taken out, or
C<all> for every section but C<[global]>.

- set :: C<[global]> settings to values. Each replaces the last line of
its name in C<[global]>, else is added at its end, adding C<[global]>
before the first section if missing.

- include :: The file to include, a line added at the end if no
C<include> line already names it.

Returns the new text.

    edit_smb_conf( "[global]\n\tworkgroup = X\n", set => { workgroup => 'HOME' }, include => '/etc/samba/x.conf' );
    # "[global]\n\tworkgroup = HOME\ninclude = /etc/samba/x.conf\n"

=cut

sub edit_smb_conf {
	my ( $text, %opts ) = @_;

	my $sections = smb_sections($text);
	my %remove   = map { lc($_) => 1 } ( ref( $opts{remove} ) eq 'ARRAY' ? @{ $opts{remove} } : () );
	my $all      = ( $opts{remove} // '' ) eq 'all';
	my @kept     = grep {
		my $name = lc( $_->{name} // '' );
		!defined( $_->{name} ) || $name eq 'global' || ( !$all && !$remove{$name} )
	} @{$sections};

	my $set = $opts{set} // {};
	if ( %{$set} ) {
		my ($global) = grep { lc( $_->{name} // '' ) eq 'global' } @kept;
		if ( !defined($global) ) {
			$global = { name => 'global', lines => ['[global]'] };
			splice( @kept, 1, 0, $global );
		}
		my %last;
		foreach my $index ( 0 .. $#{ $global->{lines} } ) {
			next if $global->{lines}[$index] !~ /\A\s*([^=\[#;]+?)\s*=/;
			$last{ System::InvAndConf::Shares::SMB::normalize_name($1) } = $index;
		}
		my @added;
		foreach my $name ( sort( keys( %{$set} ) ) ) {
			my $line = "\t" . $name . ' = ' . $set->{$name};
			if ( exists( $last{$name} ) ) {
				$global->{lines}[ $last{$name} ] = $line;
			} else {
				push( @added, $line );
			}
		}
		# Added after the last setting, before any blank lines ending it.
		my $at = scalar( @{ $global->{lines} } );
		$at-- while $at > 1 && $global->{lines}[ $at - 1 ] =~ /\A\s*\z/;
		splice( @{ $global->{lines} }, $at, 0, @added );
	} ## end if ( %{$set} )

	my @lines = map { @{ $_->{lines} } } @kept;
	if ( defined( $opts{include} ) ) {
		my $named = grep { /\A\s*include\s*=\s*\Q$opts{include}\E\s*\z/i } @lines;
		push( @lines, 'include = ' . $opts{include} ) if !$named;
	}

	return join( '', map { $_ . "\n" } @lines );
} ## end sub edit_smb_conf

=head2 smb_include

Returns the text of the shares file, a section per share, sorted by
name, C<path> first and the options after, sorted.

    smb_include( { data => { path => '/srv/data', options => { 'read only' => 'no' } } } );
    # "# Managed by DangerNoodle, changes here are overwritten.\n\n[data]\n\tpath = /srv/data\n\tread only = no\n"

=cut

sub smb_include {
	my ($shares) = @_;

	my $text = System::InvAndConf::Util::managed_header('#') . "\n";
	foreach my $name ( sort { lc($a) cmp lc($b) } keys( %{$shares} ) ) {
		my $share = $shares->{$name};
		$text .= "\n[" . $name . "]\n";
		$text .= "\tpath = " . $share->{path} . "\n" if defined( $share->{path} );
		my $options = $share->{options} // {};
		foreach my $option (
			sort {
				System::InvAndConf::Shares::SMB::normalize_name($a)
					cmp System::InvAndConf::Shares::SMB::normalize_name($b)
			}
			keys( %{$options} )
			)
		{
			$text
				.= "\t"
				. System::InvAndConf::Shares::SMB::normalize_name($option) . ' = '
				. smb_value( $options->{$option} ) . "\n";
		} ## end foreach my $option ( sort { System::InvAndConf::Shares::SMB::normalize_name...})
	} ## end foreach my $name ( sort { lc($a) cmp lc($b) } keys...)

	return $text;
} ## end sub smb_include

# _check_export
#
# Checks one entry of a config's nfs, for check_config.
#
# Args...
#   - name :: The path, or 'V4:'.
#   - export :: Its hash ref, of clients and, for V4:, path.
#
# Returns a list of what is wrong.
#
# Example...
#   _check_export( '/srv', { clients => { '*' => ['ro'] } } );    # ()
sub _check_export {
	my ( $name, $export ) = @_;

	my @errors;
	if ( $name ne 'V4:' && !valid_path($name) ) {
		push( @errors, 'nfs path "' . $name . '" is not an absolute path without whitespace, quotes, \, or #' );
	}
	if ( ref($export) ne 'HASH' ) {
		push( @errors, 'nfs ' . $name . ' is not a hash of clients' );
		return @errors;
	}
	push( @errors,
		System::InvAndConf::Util::unknown_keys( $export, 'nfs ' . $name, 'clients', ( $name eq 'V4:' ? 'path' : () ) )
	);
	if ( $name eq 'V4:' && !valid_path( $export->{path} ) ) {
		push( @errors, 'nfs V4: needs a path, the NFSv4 root' );
	}
	my $clients = $export->{clients};
	if ( ref($clients) ne 'HASH' || !%{$clients} ) {
		push( @errors, 'nfs ' . $name . ' clients is not a hash of clients to options, with at least one' );
		return @errors;
	}
	foreach my $client ( sort( keys( %{$clients} ) ) ) {
		if ( !valid_client($client) ) {
			push( @errors,
				'nfs ' . $name . ' client "' . $client . '" is not a host, netgroup, network as CIDR, or *' );
			next;
		}
		if ( ref( $clients->{$client} ) ne 'ARRAY' ) {
			push( @errors, 'nfs ' . $name . ' ' . $client . ' options is not an array' );
			next;
		}
		foreach my $option ( @{ $clients->{$client} } ) {
			next if valid_option($option);
			push( @errors, 'nfs ' . $name . ' ' . $client . ' option "' . ( $option // '' ) . '" is not valid' );
		}
	} ## end foreach my $client ( sort( keys( %{$clients} ) ...))

	return @errors;
} ## end sub _check_export

# _check_share
#
# Checks one entry of a config's smb, for check_config.
#
# Args...
#   - name :: The share's name.
#   - share :: Its hash ref, of path and options.
#
# Returns a list of what is wrong.
#
# Example...
#   _check_share( 'data', { path => '/srv/data' } );    # ()
sub _check_share {
	my ( $name, $share ) = @_;

	my @errors;
	push( @errors, 'smb share name "' . $name . '" is not valid' ) if !valid_share_name($name);
	if ( ref($share) ne 'HASH' ) {
		push( @errors, 'smb ' . $name . ' is not a hash of path and options' );
		return @errors;
	}
	push( @errors, System::InvAndConf::Util::unknown_keys( $share, 'smb ' . $name, qw(path options) ) );
	if ( defined( $share->{path} ) ) {
		push( @errors, 'smb ' . $name . ' path is not an absolute path without whitespace, quotes, \, or #' )
			if !valid_path( $share->{path} );
	} elsif ( lc($name) ne 'homes' && lc($name) ne 'printers' ) {
		push( @errors, 'smb ' . $name . ' needs a path' );
	}
	my $options = $share->{options} // {};
	if ( ref($options) ne 'HASH' ) {
		push( @errors, 'smb ' . $name . ' options is not a hash' );
		return @errors;
	}
	foreach my $option ( sort( keys( %{$options} ) ) ) {
		if ( System::InvAndConf::Shares::SMB::normalize_name($option) eq 'path' ) {
			push( @errors, 'smb ' . $name . ' option path is set via path' );
			next;
		}
		push( @errors, _check_smb_option( 'smb ' . $name, $option, $options->{$option} ) );
	}

	return @errors;
} ## end sub _check_share

# _check_smb_option
#
# Checks a Samba option name and value.
#
# Args...
#   - where :: What it is in, for the errors, such as 'smb data'.
#   - name :: The option's name.
#   - value :: Its value.
#
# Returns a list of what is wrong.
#
# Example...
#   _check_smb_option( 'smb_global', 'include', '/x' );    # ( 'smb_global include is not taken, ...' )
sub _check_smb_option {
	my ( $where, $name, $value ) = @_;

	my $normal = System::InvAndConf::Shares::SMB::normalize_name($name);
	return ( $where . ' option "' . $name . '" is not lower case letters, digits, spaces, :, _, or -' )
		if $normal ne $name || $name !~ /\A[a-z0-9][a-z0-9 :_\-]{0,127}\z/;
	return ( $where . ' ' . $name . ' ' . $SMB_REFUSED_OPTIONS{$name} ) if exists( $SMB_REFUSED_OPTIONS{$name} );
	if ( !defined($value) || ( ref($value) && !System::InvAndConf::Util::is_bool($value) ) ) {
		return ( $where . ' ' . $name . ' is not a string, number, or true or false' );
	}
	if ( !ref($value) && ( "$value" =~ /[\x00-\x1f\x7f]/ || length("$value") > 4096 ) ) {
		return ( $where . ' ' . $name . ' may not have control characters, such as newlines' );
	}

	return ();
} ## end sub _check_smb_option

# _plan_nfs
#
# Plans a config's NFS exports, for plan.
#
# Args...
#   - state :: The planning state hash ref, as plan makes it, of plan,
#     facts, opts, and steps, an array ref.
#   - config :: The config hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_nfs( \%state, { nfs => { '/srv' => { clients => { '*' => ['ro'] } } } } );
sub _plan_nfs {
	my ( $state, $config ) = @_;

	my $facts   = $state->{facts}{nfs} // {};
	my $os      = $state->{facts}{os}  // $OSNAME;
	my $file    = $System::InvAndConf::Shares::NFS::EXPORTS_FILE;
	my $whole   = $config->{whole_nfs} ? 1 : 0;
	my $wanted  = $config->{nfs} // {};
	my @absent  = @{ ( $config->{absent} // {} )->{nfs} // [] };
	my $refused = sub { System::InvAndConf::Steps::skip( $state->{plan}, 'nfs', $_[0], $_[1], 1 ) };
	# Without nfs, the block is left as it is, absent only taking out what
	# is outside it.
	my $managed = defined( $config->{nfs} ) || $whole;

	if ( $os ne 'freebsd' && !$facts->{exportfs} ) {
		$refused->( 'nfs', 'exportfs is not installed, install it via System::InvAndConf::Packages::Config' );
		return;
	}
	if ( $os eq 'freebsd' && !$facts->{read_by_mountd} ) {
		$refused->( 'nfs', 'mountd_flags lists exports files without ' . $file . ', so mountd would not read it' );
		return;
	}

	# What else exports, parsed, as name and client to where.
	my $parse = sub {
		my ($text) = @_;
		return $os eq 'freebsd'
			? System::InvAndConf::Shares::NFS::parse_freebsd_exports($text)
			: System::InvAndConf::Shares::NFS::parse_linux_exports($text);
	};
	my ( $before, $block, $after ) = split_block( $facts->{exports} );
	# a dir made this run is its own filesystem
	my %filesystems = ( %{ $facts->{filesystems} // {} }, map { $_ => $_ } keys( %{ $state->{made} } ) );
	# What a client may be exported once under, the V4 root, the
	# filesystem on FreeBSD, as mountd takes a host once per filesystem,
	# or the dir.
	my $key_of = sub {
		my ( $dir, $is_v4 ) = @_;
		return 'V4:'                               if $is_v4;
		return $filesystems{$dir} // $dir if $os eq 'freebsd';
		return $dir;
	};
	my %elsewhere;
	my $note = sub {
		my ( $text, $where ) = @_;
		foreach my $line ( @{ $parse->($text)->{lines} } ) {
			foreach my $dir ( @{ $line->{dirs} } ) {
				my $key = $key_of->( $dir, $line->{v4} );
				foreach my $client ( @{ $line->{clients} } ) {
					$elsewhere{$key}{ $client->{client} } //= $where;
				}
				$elsewhere{_paths}{$dir} //= $where if !$line->{v4};
			}
		}
	}; ## end $note = sub
	foreach my $path ( sort( keys( %{ $facts->{others} // {} } ) ) ) {
		$note->( $facts->{others}{$path}, $path . ', which is not edited' );
	}
	$note->(
		$before . $after,
		$file
			. ' outside the '
			. System::InvAndConf::Util::tool_display_name()
			. ' block, set whole_nfs or remove it there'
	) if !$whole;

	my %exports;
	my %keep;
	foreach my $name ( sort( keys( %{$wanted} ) ) ) {
		my $is_v4 = $name eq 'V4:';
		my $path  = $is_v4 ? $wanted->{$name}{path} : $name;
		if ( $is_v4 && $os ne 'freebsd' ) {
			$refused->( $name, 'is FreeBSD only, Linux sets the NFSv4 root via fsid=0' );
			next;
		}
		if ( !$is_v4 && !$facts->{exists}{$path} && !$state->{made}{$path} ) {
			# Its filesystem may just not be mounted, so what exports it now
			# is kept rather than dropped.
			$refused->( $name, 'is not a dir, so its export, if any, is left as it is' );
			$keep{$path} = 1;
			next;
		}
		if ( defined( $facts->{zfs}{$path} ) ) {
			$refused->( $name, 'is shared via sharenfs on ' . $facts->{zfs}{$path} . ', which System::InvAndConf::Storage::Config::ZFS sets' );
			next;
		}
		my $key = $key_of->( $path, $is_v4 );
		my %clients;
		foreach my $client ( sort( keys( %{ $wanted->{$name}{clients} } ) ) ) {
			my @options = @{ $wanted->{$name}{clients}{$client} };
			if ( $os eq 'freebsd' ) {
				my $why;
				$why = 'is a netgroup, which FreeBSD names without @' if $client                   =~ /\A@/;
				$why = 'is a wildcard, which FreeBSD does not take'   if $client ne '*' && $client =~ /[*?]/;
				my ($bad) = grep { /\A(?:network|mask)(?:=|\z)/ } @options;
				$why = 'has the option ' . $bad . ', give the network as the client' if defined($bad);
				if ( defined($why) ) {
					$refused->( $name . ' ' . $client, $why );
					next;
				}
			} elsif ( my ($bad) = grep { /[()]/ } @options ) {
				$refused->( $name . ' ' . $client, 'has the option ' . $bad . ', which has parens' );
				next;
			}
			if ( defined( $elsewhere{$key}{$client} ) ) {
				$refused->(
					$name . ' ' . $client,
					'is also exported'
						. ( $os eq 'freebsd' && !$is_v4 ? ' on the filesystem ' . $key : '' ) . ' in '
						. $elsewhere{$key}{$client}
				);
				next;
			}
			$clients{$client} = \@options;
		} ## end foreach my $client ( sort( keys( %{ $wanted->{$name...}})))
		next if !%clients;
		$exports{$name} = { %{ $wanted->{$name} }, clients => \%clients };
	} ## end foreach my $name ( sort( keys( %{$wanted} ) ) )

	my @lines;
	if ( $os eq 'freebsd' ) {
		my $built = freebsd_lines( \%exports, \%filesystems );
		$refused->( $_->{name} . ' ' . $_->{client}, $_->{why} ) foreach @{ $built->{refused} };
		@lines = @{ $built->{lines} };
	} else {
		@lines = linux_lines( \%exports );
	}
	# the lines of ours now that only export dirs kept, as they are
	my $ours = $whole ? $facts->{exports} : $block;
	if ( %keep && defined($ours) ) {
		my @raw = split( /\n/, $ours );
		foreach my $line ( @{ $parse->($ours)->{lines} } ) {
			next if $line->{v4} || grep { !$keep{$_} } @{ $line->{dirs} };
			push( @lines, @raw[ $line->{line} - 1 .. $line->{last} - 1 ] );
		}
	}

	my $content;
	if ($whole) {
		$content = exports_block( \@lines );
	} else {
		my %in_block;
		if ( !$managed && defined($block) ) {
			%in_block = map { $_ => 1 } map { @{ $_->{dirs} } } grep { !$_->{v4} } @{ $parse->($block)->{lines} };
		}
		my @remove;
		foreach my $path (@absent) {
			if ( $in_block{$path} && !defined( $elsewhere{_paths}{$path} ) ) {
				System::InvAndConf::Steps::skip(
					$state->{plan},
					'nfs',
					$path,
					'is only in the '
						. System::InvAndConf::Util::tool_display_name()
						. ' block, which absent does not touch, so it is left as it is',
					0
				);
				next;
			}
			my $where = $elsewhere{_paths}{$path};
			if ( defined( $facts->{zfs}{$path} ) ) {
				$refused->( $path, 'is shared via sharenfs on ' . $facts->{zfs}{$path} . ', which System::InvAndConf::Storage::Config::ZFS sets' );
			} elsif ( defined($where) && $where !~ /\A\Q$file\E / ) {
				$refused->( $path, 'is exported in ' . $where );
			} else {
				push( @remove, $path );
			}
		} ## end foreach my $path (@absent)
		$before = remove_exports( $before, $os, \@remove ) if @remove;
		$after  = remove_exports( $after,  $os, \@remove ) if @remove;
		$before .= "\n" if $before ne '' && $before !~ /\n\z/;
		$content = $before . ( $managed ? exports_block( \@lines ) : ( $block // '' ) ) . $after;
	} ## end else [ if ($whole) ]

	my @steps
		= System::InvAndConf::Steps::file_step( path => $file, current => $facts->{exports}, content => $content );
	return if !@steps;
	push(
		@{ $state->{steps} },
		map { +{ %{$_}, kind => 'nfs', group => 'nfs', item => $file, summary => 'set the exports in ' . $file } }
			@steps
	);

	if ( $os eq 'freebsd' ) {
		if ( !$facts->{mountd_running} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'nfs', 'mountd',
				'is not running, the exports take effect when it starts', 0 );
			return;
		}
		my @reload = ( 'service', 'mountd', 'reload' );
		push(
			@{ $state->{steps} },
			{
				name    => 'reload',
				kind    => 'nfs',
				group   => 'nfs',
				item    => 'mountd',
				summary => 'reload mountd',
				command => \@reload
			},
			{
				name    => 'check',
				kind    => 'nfs',
				group   => 'nfs',
				item    => 'showmount',
				summary => 'check showmount -e lists the exports',
				command => [ 'showmount', '-e', 'localhost' ],
				expect  => [ sort( grep { $_ ne 'V4:' } keys(%exports) ) ],
				check   => 1,
				rerun   => \@reload,
			}
		);
	} else {
		my @reload = ( 'exportfs', '-ra' );
		push(
			@{ $state->{steps} },
			{
				name    => 'reload',
				kind    => 'nfs',
				group   => 'nfs',
				item    => 'exportfs',
				summary => 'export them via exportfs -ra',
				command => \@reload,
				check   => 1,
				rerun   => \@reload,
			}
		);
	} ## end else [ if ( $os eq 'freebsd' ) ]

	return;
} ## end sub _plan_nfs

# _plan_smb
#
# Plans a config's Samba shares and settings, for plan.
#
# Args...
#   - state :: The planning state hash ref.
#   - config :: The config hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_smb( \%state, { smb => { data => { path => '/srv/data' } } } );
sub _plan_smb {
	my ( $state, $config ) = @_;

	my $facts   = $state->{facts}{smb} // {};
	my $whole   = $config->{whole_smb} ? 1 : 0;
	my $wanted  = $config->{smb} // {};
	my @absent  = @{ ( $config->{absent} // {} )->{smb} // [] };
	my $refused = sub { System::InvAndConf::Steps::skip( $state->{plan}, 'smb', $_[0], $_[1], 1 ) };
	# With only absent, the shares file is left as it is, absent only taking
	# out what is in smb.conf.
	my $managed = defined( $config->{smb} ) || defined( $config->{smb_global} ) || $whole;

	if ( !$facts->{installed} ) {
		$refused->( 'smb', 'testparm is not installed, install Samba via System::InvAndConf::Packages::Config' );
		return;
	}
	if ( !defined( $facts->{conf} ) ) {
		$refused->( 'smb', $facts->{conf_path} . ' is not there' );
		return;
	}
	my $conf_path = $facts->{conf_path};

	# Where each share is defined, other than the shares file.
	my %in_conf = map { lc( $_->{name} ) => 1 }
		grep { defined( $_->{name} ) && lc( $_->{name} ) ne 'global' } @{ smb_sections( $facts->{conf} ) };
	my %in_include;
	my %global_in;
	foreach my $path ( sort( keys( %{ $facts->{includes} // {} } ) ) ) {
		my $section = 'global';
		foreach my $line ( split( /\n/, $facts->{includes}{$path} ) ) {
			if ( $line =~ /\A\s*\[([^\]]+)\]\s*\z/ ) {
				$section = lc($1);
				$in_include{$section} //= $path if $section ne 'global';
				next;
			}
			next if $section ne 'global' || $line !~ /\A\s*([^=#;]+?)\s*=/;
			$global_in{ System::InvAndConf::Shares::SMB::normalize_name($1) } //= $path;
		}
	} ## end foreach my $path ( sort( keys( %{ $facts->{includes...}})))

	# The shares in our file now, as smb_include takes them, by lower case
	# name, for keeping one whose dir is not there.
	my %in_ours;
	foreach my $section ( @{ smb_sections( $facts->{include} ) } ) {
		next if !defined( $section->{name} ) || lc( $section->{name} ) eq 'global';
		my %share = ( options => {} );
		foreach my $line ( @{ $section->{lines} } ) {
			next if $line !~ /\A\s*([^=\[#;]+?)\s*=\s*(.*?)\s*\z/;
			if ( lc($1) eq 'path' ) {
				$share{path} = $2;
			} else {
				$share{options}{$1} = $2;
			}
		}
		$in_ours{ lc( $section->{name} ) } = \%share;
	} ## end foreach my $section ( @{ smb_sections( $facts->{include} ) } )

	my %shares;
	foreach my $name ( sort( keys( %{$wanted} ) ) ) {
		my $share = $wanted->{$name};
		my $path  = $share->{path};
		if ( defined($path) && !$facts->{exists}{$path} && !$state->{made}{$path} ) {
			# Its filesystem may just not be mounted, so one shared now is kept
			# rather than dropped.
			if ( $in_ours{ lc($name) } ) {
				$refused->( $name, $path . ' is not a dir, so the share is kept as it is' );
				$shares{$name} = $in_ours{ lc($name) };
			} else {
				$refused->( $name, $path . ' is not a dir' );
			}
			next;
		} ## end if ( defined($path) && !$facts->{exists}...)
		if ( defined($path) && defined( $facts->{zfs}{$path} ) ) {
			$refused->( $name, 'is shared via sharesmb on ' . $facts->{zfs}{$path} . ', which System::InvAndConf::Storage::Config::ZFS sets' );
			next;
		}
		if ( defined( $in_include{ lc($name) } ) ) {
			$refused->( $name, 'is also defined in ' . $in_include{ lc($name) } . ', which is not edited' );
			next;
		}
		if ( $in_conf{ lc($name) } && !$whole ) {
			$refused->( $name, 'is also defined in ' . $conf_path . ', set whole_smb or remove it there' );
			next;
		}
		$shares{$name} = $share;
	} ## end foreach my $name ( sort( keys( %{$wanted} ) ) )

	my @remove;
	if ($whole) {
		foreach my $name ( sort( keys(%in_include) ) ) {
			next if grep { lc($_) eq $name } keys(%shares);
			next if grep { lc($_) eq $name } keys( %{$wanted} );
			$refused->( $name, 'is defined in ' . $in_include{$name} . ', which is not edited, remove it there' );
		}
	} else {
		foreach my $name (@absent) {
			if ( defined( $in_include{ lc($name) } ) ) {
				$refused->( $name, 'is defined in ' . $in_include{ lc($name) } . ', which is not edited' );
				next;
			}
			if ( !$managed && $in_ours{ lc($name) } && !$in_conf{ lc($name) } ) {
				System::InvAndConf::Steps::skip(
					$state->{plan},
					'smb',
					$name,
					'is only in '
						. $facts->{include_path}
						. ', which absent does not touch, so it is left as it is',
					0
				);
				next;
			} ## end if ( !$managed && $in_ours{ lc($name) } &&...)
			push( @remove, $name ) if $in_conf{ lc($name) };
		} ## end foreach my $name (@absent)
	} ## end else [ if ($whole) ]

	# The [global] settings now, from smb.conf.
	my %current;
	foreach my $section ( @{ smb_sections( $facts->{conf} ) } ) {
		next if lc( $section->{name} // '' ) ne 'global';
		foreach my $line ( @{ $section->{lines} } ) {
			next if $line !~ /\A\s*([^=\[#;]+?)\s*=\s*(.*?)\s*\z/;
			$current{ System::InvAndConf::Shares::SMB::normalize_name($1) } = $2;
		}
	}
	my %set;
	foreach my $name ( sort( keys( %{ $config->{smb_global} // {} } ) ) ) {
		my $value = smb_value( $config->{smb_global}{$name} );
		if ( defined( $global_in{$name} ) ) {
			$refused->( $name, 'is also set in ' . $global_in{$name} . ', which smb.conf includes' );
			next;
		}
		next if defined( $current{$name} ) && lc( $current{$name} ) eq lc($value);
		$set{$name} = $value;
	}

	my @steps;
	my $include_wanted = $managed && ( %shares || defined( $facts->{include} ) || $whole );
	if ($include_wanted) {
		push(
			@steps,
			map {
				+{ %{$_}, item => $facts->{include_path}, summary => 'set the shares in ' . $facts->{include_path} }
			} System::InvAndConf::Steps::file_step(
				path    => $facts->{include_path},
				current => $facts->{include},
				content => smb_include( \%shares )
			)
		);
	} ## end if ($include_wanted)
	my $conf = edit_smb_conf(
		$facts->{conf},
		remove => ( $whole ? 'all' : \@remove ),
		set    => \%set,
		# Also with the shares file left as it is, as an include line after the
		# last share is taken out with it.
		( ( $include_wanted || defined( $facts->{include} ) ) ? ( include => $facts->{include_path} ) : () ),
	);
	push( @steps,
		map { +{ %{$_}, item => $conf_path, summary => 'edit ' . $conf_path } }
			System::InvAndConf::Steps::file_step( path => $conf_path, current => $facts->{conf}, content => $conf ) );
	return if !@steps;
	push( @{ $state->{steps} }, map { +{ %{$_}, kind => 'smb', group => 'smb' } } @steps );
	push(
		@{ $state->{steps} },
		{
			name         => 'check',
			kind         => 'smb',
			group        => 'smb',
			item         => 'testparm',
			summary      => 'check the config via testparm',
			command      => [ 'testparm', '-s', $conf_path ],
			fail_pattern => $TESTPARM_ERRORS,
			check        => 1,
		}
	);
	if ( $facts->{running} ) {
		push(
			@{ $state->{steps} },
			{
				name    => 'reload',
				kind    => 'smb',
				group   => 'smb',
				item    => 'smbd',
				summary => 'reload smbd',
				command => [ 'smbcontrol', 'smbd', 'reload-config' ],
			}
		);
	} else {
		System::InvAndConf::Steps::skip( $state->{plan}, 'smb', 'smbd',
			'is not running, the config takes effect when it starts', 0 );
	}

	return;
} ## end sub _plan_smb

# _wants_nfs
#
# Says if a config touches NFS.
#
# Args...
#   - config :: The config hash ref.
#
# Returns 1 if it has nfs, whole_nfs, or absent nfs, else 0.
#
# Example...
#   _wants_nfs( { smb => {} } );    # 0
sub _wants_nfs {
	my ($config) = @_;

	return 1 if defined( $config->{nfs} );
	return 1 if $config->{whole_nfs};
	my $absent = ref( $config->{absent} ) eq 'HASH' ? $config->{absent}{nfs} : undef;
	return 1 if @{ $absent // [] };

	return 0;
} ## end sub _wants_nfs

# _wants_smb
#
# Says if a config touches Samba.
#
# Args...
#   - config :: The config hash ref.
#
# Returns 1 if it has smb, smb_global, whole_smb, or absent smb, else 0.
#
# Example...
#   _wants_smb( { smb_global => { workgroup => 'HOME' } } );    # 1
sub _wants_smb {
	my ($config) = @_;

	return 1 if defined( $config->{smb} );
	return 1 if defined( $config->{smb_global} );
	return 1 if $config->{whole_smb};
	my $absent = ref( $config->{absent} ) eq 'HASH' ? $config->{absent}{smb} : undef;
	return 1 if @{ $absent // [] };

	return 0;
} ## end sub _wants_smb

1;
