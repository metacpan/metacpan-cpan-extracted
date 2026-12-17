package System::InvAndConf::Services::Vars;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Slurp              qw(read_file);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Services::Vars - helpers for service settings, such as rc.conf vars and env files

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Put in front of the paths of files read and written, so tests can point
# them at a fake tree.
our $ROOT = '';

=head1 SYNOPSIS

    use System::InvAndConf::Services::Vars;

    my $vars = System::InvAndConf::Services::Vars::parse_shell_vars("NGINX_OPTS=\"-q\"\n");    # { NGINX_OPTS => '-q' }
    my $text = System::InvAndConf::Services::Vars::set_shell_vars( $text, { NGINX_OPTS => '-g' }, [] );

=head1 DESCRIPTION

What the backends share for the C<set> and C<unset> actions of
L<System::InvAndConf::Services>: checking names and values, reading and editing
shell style var files, such as C</etc/default/NAME>,
C</etc/sysconfig/NAME>, and C</etc/conf.d/NAME>, writing systemd
drop-ins, and building the file steps of a plan.

Edits are made a line at a time, so comments and anything else in the
file are kept.

=head1 FUNCTIONS

=head2 valid_var_name

Returns 1 if a var name is a shell var name, letters, digits, and C<_>,
not starting with a digit, otherwise 0.

    valid_var_name('nginx_flags');    # 1
    valid_var_name('1x');             # 0

=cut

sub valid_var_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 200;
	return 1 if $name =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;

	return 0;
} ## end sub valid_var_name

=head2 valid_var_value

Returns 1 if a value can be written safely to rc.conf, a shell var file,
or a systemd C<Environment=> line, otherwise 0. Newlines, C<">, C<\>,
C<$>, and backticks are refused, as each of those formats would read
them as something else.

    valid_var_value('-c /usr/local/etc/nginx/alt.conf');    # 1
    valid_var_value('$(reboot)');                           # 0

=cut

sub valid_var_value {
	my ($value) = @_;

	return 0 if !defined($value);
	return 0 if ref($value);
	return 0 if length($value) > 4096;
	return 0 if $value =~ /[\n\r"\\\$`]/;

	return 1;
} ## end sub valid_var_value

=head2 parse_shell_vars

Parses a shell style var file, one C<NAME=value> a line, with an
optional C<export>, the value bare or in single or double quotes.
Comments and other lines are left out. Returns a hash ref of names to
values, the last of a name winning.

    parse_shell_vars("# opts\nexport NGINX_OPTS='-q'\nDAEMON_ARGS=\"\"\n");
    # { NGINX_OPTS => '-q', DAEMON_ARGS => '' }

=cut

sub parse_shell_vars {
	my ($text) = @_;

	my %vars;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*?)\s*\z/ ) {
			my $name  = $1;
			my $value = $2;
			if ( $value =~ /\A"(.*)"\z/ ) {
				$value = $1;
			} elsif ( $value =~ /\A'(.*)'\z/ ) {
				$value = $1;
			}
			$vars{$name} = $value;
		} ## end if ( $line =~ /\A\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*?)\s*\z/)
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%vars;
} ## end sub parse_shell_vars

=head2 read_shell_vars

Reads a shell style var file, see L</parse_shell_vars>. Returns a hash
ref of its vars, empty if the file is not there, or undef if it is there
but can not be read, such as for want of permission.

    read_shell_vars('/etc/conf.d/nginx');    # { NGINX_OPTS => '-q' }

=cut

sub read_shell_vars {
	my ($path) = @_;

	return {} if !-e $path;
	my $text = read_file( $path, err_mode => 'quiet' );
	return undef if !defined($text);

	return parse_shell_vars($text);
}

=head2 set_shell_vars

Returns the text of a shell style var file with vars set and others
removed. A var set replaces the first line setting it, keeping an
C<export>, the later lines setting it being dropped, or if none, is
added at the end. Values are written in double quotes.

- text :: The file's contents, an empty string for a new file.

- set :: Hash ref of names to values.

- unset :: Array ref of names to remove.

    set_shell_vars( "A=\"1\"\n", { B => '2' }, ['A'] );    # "B=\"2\"\n"

=cut

sub set_shell_vars {
	my ( $text, $set, $unset ) = @_;

	my %remove;
	foreach my $name ( @{ $unset // [] } ) {
		$remove{$name} = 1;
	}
	my %done;
	my @lines = split( /\n/, $text // '' );
	my @kept;
	foreach my $line (@lines) {
		my $lead;
		my $name;
		if ( $line =~ /\A(\s*(?:export\s+)?)([A-Za-z_][A-Za-z0-9_]*)=/ ) {
			$lead = $1;
			$name = $2;
		} else {
			push( @kept, $line );
			next;
		}
		next if $remove{$name};
		if ( exists( $set->{$name} ) ) {
			# Only the first line setting it is kept, as the value.
			next if $done{$name};
			$done{$name} = 1;
			push( @kept, $lead . $name . '="' . $set->{$name} . '"' );
			next;
		}
		push( @kept, $line );
	} ## end foreach my $line (@lines)
	foreach my $name ( sort( keys( %{$set} ) ) ) {
		next if $done{$name};
		push( @kept, $name . '="' . $set->{$name} . '"' );
	}

	return '' if !defined( $kept[0] );

	return join( "\n", @kept ) . "\n";
} ## end sub set_shell_vars

=head2 parse_dropin

Parses the C<Environment=> lines of a systemd drop-in, as written by
L</dropin_content>, into a hash ref of names to values, C<%%> read as
C<%>.

    parse_dropin("[Service]\nEnvironment=\"OPTS=-q\"\n");    # { OPTS => '-q' }

=cut

sub parse_dropin {
	my ($text) = @_;

	my %vars;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A\s*Environment\s*=\s*"?([A-Za-z_][A-Za-z0-9_]*)=(.*?)"?\s*\z/ ) {
			my $name  = $1;
			my $value = $2;
			# written doubled, as systemd takes % as starting a specifier
			$value =~ s/%%/%/g;
			$vars{$name} = $value;
		}
	}

	return \%vars;
} ## end sub parse_dropin

=head2 dropin_content

Returns the contents of a systemd drop-in setting vars, one
C<Environment=> line each, sorted, or an empty string if there are none.
A C<%> is written C<%%>, as systemd would otherwise take it as starting
a specifier.

    dropin_content( { OPTS => '-q' } );
    # "# Managed by DangerNoodle, changes here are overwritten.\n[Service]\nEnvironment=\"OPTS=-q\"\n"

=cut

sub dropin_content {
	my ($vars) = @_;

	my @names = sort( keys( %{$vars} ) );
	return '' if !defined( $names[0] );

	my $text = System::InvAndConf::Util::managed_header('#') . "\n[Service]\n";
	foreach my $name (@names) {
		# %, a specifier to systemd, such as %h for the home dir, doubled
		( my $value = $vars->{$name} ) =~ s/%/%%/g;
		$text .= 'Environment="' . $name . '=' . $value . '"' . "\n";
	}

	return $text;
} ## end sub dropin_content

1;
