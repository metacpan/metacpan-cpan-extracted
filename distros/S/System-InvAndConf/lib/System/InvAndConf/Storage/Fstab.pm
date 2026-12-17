package System::InvAndConf::Storage::Fstab;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Storage::Fstab - parsing and editing fstab files an entry at a time

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Fstab;

    my @entries = System::InvAndConf::Storage::Fstab::parse($content);
    my $new     = System::InvAndConf::Storage::Fstab::edit(
        $content,
        set => {
            'mount:/srv/nfs' => {
                device => 'nas:/export/srv', mountpoint => '/srv/nfs', fstype => 'nfs',
                options => 'ro,soft', dump => 0, pass => 0
            }
        },
        absent => ['mount:/old'],
    );

=head1 DESCRIPTION

An fstab line is the device, the mount point, the filesystem type, the
options, and on most, the dump and pass numbers, whitespace separated,
spaces and tabs in a field written as C<\040> and C<\011>. Linux and
FreeBSD write them the same.

Entries are keyed by L</key>, a mount by its mount point and swap by its
device, so the same mount point or swap device is only ever one line.
Editing touches only the lines of the keys it is told about, leaving
the rest, comments included, as they are.

=head1 FUNCTIONS

=head2 parse

Parses fstab contents. Returns a list of hash refs of C<device>,
C<mountpoint>, C<fstype>, C<options>, C<dump>, and C<pass>, the last two
undef if not given, with escapes undone, in order. Comments, blank
lines, and lines with fewer than four fields are left out.

    my @entries = parse("/dev/ada0p2 / ufs rw 1 1\n");
    # ( { device => '/dev/ada0p2', mountpoint => '/', fstype => 'ufs', options => 'rw', dump => 1, pass => 1 } )

=cut

sub parse {
	my ($content) = @_;

	my @entries;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		my $entry = _parse_line($line);
		push( @entries, $entry ) if defined($entry);
	}

	return @entries;
} ## end sub parse

=head2 key

Returns the key of an entry, C<swap:DEVICE> for swap, else
C<mount:MOUNTPOINT>.

    key( { device => '/dev/ada0p3', mountpoint => 'none', fstype => 'swap' } );    # 'swap:/dev/ada0p3'

=cut

sub key {
	my ($entry) = @_;

	return 'swap:' . $entry->{device} if ( $entry->{fstype} // '' ) eq 'swap';
	return 'mount:' . $entry->{mountpoint};
}

=head2 line

Returns the fstab line of an entry, tab separated, without a newline.
Dump and pass default to 0.

    line( { device => 'tmpfs', mountpoint => '/scratch', fstype => 'tmpfs', options => 'size=2g' } );
    # "tmpfs\t/scratch\ttmpfs\tsize=2g\t0\t0"

=cut

sub line {
	my ($entry) = @_;

	my @fields;
	foreach my $field_name (qw(device mountpoint fstype options)) {
		push( @fields, escape( $entry->{$field_name} ) );
	}
	push( @fields, $entry->{dump} // 0 );
	push( @fields, $entry->{pass} // 0 );

	return join( "\t", @fields );
} ## end sub line

=head2 edit

Edits fstab contents. Returns the new contents.

- content :: The current contents, undef for none.

- set :: Hash ref of keys, see L</key>, to entries. The first line of a
key is replaced by the entry, any more removed, or if it has none, it
is added at the end.

- absent :: Array ref of keys whose lines are removed.

    my $new = edit( $content, set => { 'mount:/scratch' => $entry }, absent => ['swap:/dev/ada0p3'] );

=cut

sub edit {
	my ( $content, %opts ) = @_;

	my %set = %{ $opts{set} // {} };
	my %absent;
	foreach my $key ( @{ $opts{absent} // [] } ) {
		$absent{$key} = 1;
	}
	my %done;
	my @lines;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		my $entry = _parse_line($line);
		if ( defined($entry) ) {
			my $key = key($entry);
			if ( exists( $set{$key} ) ) {
				next if $done{$key};
				$done{$key} = 1;
				push( @lines, line( $set{$key} ) );
				next;
			}
			next if $absent{$key};
		} ## end if ( defined($entry) )
		push( @lines, $line );
	} ## end foreach my $line ( split( /\n/, $content // '' ...))
	foreach my $key ( sort( keys(%set) ) ) {
		next if $done{$key};
		push( @lines, line( $set{$key} ) );
	}

	return '' if !defined( $lines[0] );
	return join( "\n", @lines ) . "\n";
} ## end sub edit

=head2 escape

Returns a field with spaces, tabs, and backslashes written as octal
escapes, as fstab wants.

    escape('/mnt/my files');    # '/mnt/my\040files'

=cut

sub escape {
	my ($field) = @_;

	$field //= '';
	$field =~ s/\\/\\134/g;
	$field =~ s/ /\\040/g;
	$field =~ s/\t/\\011/g;

	return $field;
} ## end sub escape

=head2 unescape

Undoes L</escape>, and any other three digit octal escape.

    unescape('/mnt/my\040files');    # '/mnt/my files'

=cut

sub unescape {
	my ($field) = @_;

	return undef if !defined($field);
	# decode three digit octal escapes, such as \040 for a space
	$field =~ s/\\([0-7]{3})/chr(oct($1))/ge;

	return $field;
}

=head2 has_option

Returns 1 if a comma separated options string has an option, matched by
name, so C<size> matches C<size=2g>, else 0.

    has_option( 'rw,noauto', 'noauto' );    # 1

=cut

sub has_option {
	my ( $options, $name ) = @_;

	foreach my $option ( split( /,/, $options // '' ) ) {
		return 1 if $option eq $name;
		# an option with a value, such as size=2g
		return 1 if $option =~ /\A\Q$name\E=/;
	}

	return 0;
} ## end sub has_option

=head2 valid_mountpoint

Returns 1 if a mount point is an absolute path of at most 1024
characters, without whitespace, C<#>, control characters, C<//>, C<.> or
C<..> parts, or a trailing C</>, other than C</> itself, else 0.

    valid_mountpoint('/srv/nfs');    # 1

=cut

sub valid_mountpoint {
	my ($path) = @_;

	return 0 if !defined($path);
	return 0 if ref($path);
	return 0 if length($path) > 1024;
	return 1 if $path eq '/';
	return 0 if $path !~ m{\A/[^\s#\x00-\x1f\x7f]+\z};
	return 0 if $path =~ m{/\z};
	return 0 if $path =~ m{//};
	# no part that is . or ..
	return 0 if $path =~ m{(?:\A|/)\.\.?(?:/|\z)};
	return 1;
} ## end sub valid_mountpoint

=head2 valid_device

Returns 1 if a device, as the first field, is something mount or swapon
takes, such as C</dev/ada0p3>, C<UUID=...>, C<host:/export>,
C<//host/share>, or C<tmpfs>, else 0. It may not be empty, be over 1024
characters, start with C<->, which would be read as an option, or have
whitespace, C<#>, or control characters.

    valid_device('nas:/export/srv');    # 1

=cut

sub valid_device {
	my ($device) = @_;

	return 0 if !defined($device);
	return 0 if ref($device);
	return 0 if $device eq '';
	return 0 if length($device) > 1024;
	return 0 if $device =~ /[\s#\x00-\x1f\x7f]/;
	return 0 if $device =~ /\A-/;
	return 1;
} ## end sub valid_device

=head2 valid_fstype

Returns 1 if a filesystem type is at most 64 lowercase letters, digits,
and C<. _ + ->, starting with a letter or digit, such as C<nfs>,
C<ext4>, or C<fuse.sshfs>, else 0.

    valid_fstype('nfs');    # 1

=cut

sub valid_fstype {
	my ($fstype) = @_;

	return 0 if !defined($fstype);
	return 0 if ref($fstype);
	return 0 if length($fstype) > 64;
	return 1 if $fstype =~ /\A[a-z0-9][a-z0-9._+\-]*\z/;
	return 0;
}

=head2 valid_options

Returns 1 if an options string is comma separated options, at most 1024
characters, without whitespace, C<#>, control characters, or an empty
option from a leading, trailing, or doubled comma, else 0.

    valid_options('ro,soft,x-systemd.automount');    # 1

=cut

sub valid_options {
	my ($options) = @_;

	return 0 if !defined($options);
	return 0 if ref($options);
	return 0 if $options eq '';
	return 0 if length($options) > 1024;
	return 0 if $options =~ /[\s#\x00-\x1f\x7f]/;
	# no empty option, so no leading, trailing, or doubled comma
	return 0 if $options =~ /\A,/;
	return 0 if $options =~ /,,/;
	return 0 if $options =~ /,\z/;
	return 1;
} ## end sub valid_options

# _parse_line
#
# Parses one fstab line.
#
# Args...
#   - line :: The line.
#
# Returns a hash ref as parse gives, or undef for a comment, blank, or
# line with fewer than four fields.
#
# Example...
#   _parse_line("tmpfs /scratch tmpfs size=2g 0 0");
#   # { device => 'tmpfs', mountpoint => '/scratch', fstype => 'tmpfs', options => 'size=2g', dump => 0, pass => 0 }
sub _parse_line {
	my ($line) = @_;

	return undef if $line =~ /\A\s*(?:#|\z)/;
	my @fields = split( ' ', $line );
	return undef if !defined( $fields[3] );

	return {
		device     => unescape( $fields[0] ),
		mountpoint => unescape( $fields[1] ),
		fstype     => $fields[2],
		options    => unescape( $fields[3] ),
		dump       => $fields[4],
		pass       => $fields[5],
	};
} ## end sub _parse_line

1;
