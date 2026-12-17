package Monitoring::Sneck::DangerNoodle::Agent::CMDB;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use File::Spec;
use JSON;
use MIME::Base64 qw(decode_base64);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::CMDB - the instance's CMDB config, kept locally for checks and scripts

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The files a cmdb_push hands out, as the CMDB generator makes them.
our @FILES = qw(cmdb.json cmdb.yaml cmdb.toml cmdb.sh);

# Where the CMDB system and revision they are from are noted.
our $META_FILE = 'cmdb_meta.json';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::CMDB;

    Monitoring::Sneck::DangerNoodle::Agent::CMDB::store( dir => '/var/db/dangernoodle_agent/cmdb', details => $details );
    my $services = Monitoring::Sneck::DangerNoodle::Agent::CMDB::services('/var/db/dangernoodle_agent/cmdb');

=head1 DESCRIPTION

Keeps the instance's CMDB config, as cmdb_push tasks or a pull hand it
out, see L<Monitoring::Sneck::DangerNoodle::Agent/pull_cmdb>, in a dir of
its own, so whatever on the host needs it has it, such as a
Nagios check in shell sourcing C<cmdb.sh>, or the agent's inventory
reading what C<services> lets be set. The files are as the CMDB
generator makes them...

- cmdb.json, cmdb.yaml, cmdb.toml :: The system's vars.

- cmdb.sh :: The same, as shell vars.

- cmdb_meta.json :: The C<full_name> of the CMDB system, its
C<revision>, the SHA256 of C<cmdb.json>, C<job_id>, null when pulled,
and C<time>, when they were stored.

Each is written to a temp file in the dir and renamed into place, so a
reader never sees half of one.

These are only for reading. Jobs that change something use the configs
handed out with them.

=head1 FUNCTIONS

=head2 store

Stores the files of a cmdb_push task, or removes them.

- dir :: The dir to keep them in, made if not there. Required.

- details :: The task's job details, C<files>, file names from
C<@FILES> to their base64, C<full_name>, and C<revision>, or C<remove>,
true when the instance no longer has a CMDB system. Required.

- job_id :: The job, noted in C<cmdb_meta.json>. Default :: undef, as
when pulled

- group :: The group the files are owned by, a name or GID. Default ::
the group the agent runs as

- mode :: The mode of the files, as a octal string. The dir gets the
same, with search where read is. Default :: 0640

- own_dir :: If true, the dir is the agent's own, so its mode and group
are set each time, keeping up with C<mode> and C<group>. Otherwise they
are only set on a dir it makes, so one that was there, such as
C</usr/local/etc>, is left as it is. Default :: false

- dry_run :: If true, nothing is written, removed, or changed. It is
checked the same, and returns what would be written, or removed for
C<remove>, those of the files there.

Files of C<@FILES> not handed out are removed, so none are left from
an older push. Returns a list of the files written, or removed for
C<remove>. Dies saying why if one can not be written, a file is not one
of C<@FILES>, or the mode or group is not valid.

    store( dir => $dir, details => { files => { 'cmdb.json' => $base64 }, full_name => 'www:web:web-01', revision => $sha256 } );
    # ( 'cmdb.json', 'cmdb_meta.json' )

=cut

sub store {
	my (%opts) = @_;

	my $dir     = $opts{dir}     // die("no dir\n");
	my $details = $opts{details} // {};
	my $mode    = _mode( $opts{mode} // '0640' );
	my $gid     = _gid( $opts{group} );
	my %known   = map { $_ => 1 } @FILES;
	my $files   = $details->{files} // {};
	die("files is not a hash\n") if ref($files) ne 'HASH';
	foreach my $name ( sort( keys( %{$files} ) ) ) {
		die( '"' . $name . '" is not one of ' . join( ', ', @FILES ) . "\n" ) if !$known{$name};
	}

	if ( $details->{remove} ) {
		if ( $opts{dry_run} ) {
			return grep { -e File::Spec->catfile( $dir, $_ ) } ( @FILES, $META_FILE );
		}
		my @removed = grep { unlink( File::Spec->catfile( $dir, $_ ) ) } ( @FILES, $META_FILE );
		return @removed;
	}
	die("no cmdb.json to store\n") if !defined( $files->{'cmdb.json'} );
	if ( $opts{dry_run} ) {
		return ( ( grep { defined( $files->{$_} ) } @FILES ), $META_FILE );
	}

	# Search on the dir where the files can be read, so a group that reads
	# them can reach them. Only set on the agent's own dir or one made here,
	# never on one that was there, which may be shared.
	my $dir_mode = $mode | ( ( $mode & oct('0444') ) >> 2 );
	my $set_dir  = $opts{own_dir};
	if ( !-d $dir ) {
		make_path( $dir, { mode => $dir_mode } );
		$set_dir = 1;
	}
	if ($set_dir) {
		chmod( $dir_mode, $dir ) or die( 'could not chmod ' . $dir . ': ' . $OS_ERROR . "\n" );
		chown( -1, $gid, $dir )  or die( 'could not chown ' . $dir . ': ' . $OS_ERROR . "\n" );
	}

	my $json = decode_base64( $files->{'cmdb.json'} );
	require Digest::SHA;
	my %meta = (
		full_name => $details->{full_name},
		revision  => $details->{revision} // Digest::SHA::sha256_hex($json),
		job_id    => $opts{job_id},
		time      => time,
	);
	my @written;

	foreach my $name (@FILES) {
		my $path = File::Spec->catfile( $dir, $name );
		if ( !defined( $files->{$name} ) ) {
			unlink($path);
			next;
		}
		_write_file( $path, decode_base64( $files->{$name} ), $mode, $gid );
		push( @written, $name );
	}
	my $meta_json = JSON->new->utf8->canonical(1)->encode( \%meta );
	_write_file( File::Spec->catfile( $dir, $META_FILE ), $meta_json, $mode, $gid );

	return ( @written, $META_FILE );
} ## end sub store

=head2 vars

Reads the stored C<cmdb.json>. Returns its vars as a hash ref, or undef
if there is none or it is not a JSON hash.

    my $vars = vars('/var/db/dangernoodle_agent/cmdb');
    # { DN_FULL_NAME => 'www:web:web-01', services => { ... }, ... }

=cut

sub vars {
	my ($dir) = @_;

	my $text = read_file( File::Spec->catfile( $dir, 'cmdb.json' ), binmode => ':raw', err_mode => 'quiet' );
	return undef if !defined($text);
	my $vars = eval { decode_json($text) };

	return ref($vars) eq 'HASH' ? $vars : undef;
}

=head2 meta

Reads the stored C<cmdb_meta.json>, as L</store> writes it. Returns a
hash ref, or undef if there is none.

    my $meta = meta('/var/db/dangernoodle_agent/cmdb');
    # { full_name => 'www:web:web-01', revision => '9f86d0...', job_id => 42, time => 1762160000 }

=cut

sub meta {
	my ($dir) = @_;

	my $text = read_file( File::Spec->catfile( $dir, $META_FILE ), binmode => ':raw', err_mode => 'quiet' );
	return undef if !defined($text);
	my $meta = eval { decode_json($text) };

	return ref($meta) eq 'HASH' ? $meta : undef;
}

# _write_file
#
# Writes a file via a temp file in the same dir, renamed into place, with
# its mode and group set first, so a reader never sees half of it or it
# readable by more than meant.
#
# Args...
#   - path :: The file.
#   - content :: What to write, bytes.
#   - mode :: The mode, as a number.
#   - gid :: The group, as a number.
#
# Returns nothing. Dies saying why if it can not be written.
#
# Example...
#   _write_file( '/var/db/dangernoodle_agent/cmdb/cmdb.sh', "SLUG='www'\n", oct('0640'), 0 );
sub _write_file {
	my ( $path, $content, $mode, $gid ) = @_;

	my $temp = $path . '.tmp.' . $PID;
	if ( !write_file( $temp, { binmode => ':raw', err_mode => 'quiet', perms => oct('0600') }, $content ) ) {
		die( 'could not write ' . $temp . ': ' . $OS_ERROR . "\n" );
	}
	my $ok = chown( -1, $gid, $temp ) && chmod( $mode, $temp ) && rename( $temp, $path );
	if ( !$ok ) {
		my $error = $OS_ERROR;
		unlink($temp);
		die( 'could not put ' . $path . ' in place: ' . $error . "\n" );
	}

	return;
} ## end sub _write_file

# _mode
#
# Checks a file mode from the config.
#
# Args...
#   - mode :: A octal string, such as '0640' or '640'.
#
# Returns the mode as a number. Dies if it is not one, or it lets
# others write.
#
# Example...
#   _mode('0640');    # 416
sub _mode {
	my ($mode) = @_;

	die( 'cmdb_mode "' . ( $mode // '' ) . "\" is not a octal mode such as 0640\n" )
		if ref($mode) || $mode !~ /\A0?[0-7]{3}\z/;
	my $number = oct($mode);
	die( 'cmdb_mode "' . $mode . "\" may not let the group or others write\n" ) if $number & oct('0022');

	return $number;
} ## end sub _mode

# _gid
#
# Works out the group the files are owned by.
#
# Args...
#   - group :: A group name or GID, or undef for the group the agent runs
#     as.
#
# Returns the GID. Dies if there is no such group.
#
# Example...
#   _gid('nagios');    # 181
#   _gid(undef);       # the agent's own, such as 0
sub _gid {
	my ($group) = @_;

	return ( split( ' ', $EGID ) )[0] + 0 if !defined($group) || $group eq '';
	return $group + 0                     if $group =~ /\A[0-9]+\z/;
	my $gid = getgrnam($group);
	die( 'cmdb_group "' . $group . "\" is not a group\n" ) if !defined($gid);

	return $gid;
} ## end sub _gid

1;
