package System::InvAndConf::Motd::Inventory::Message;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use Digest::SHA              qw(sha256_hex);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Motd::Inventory::Message - the message of the day

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The motd file for each OS, keyed by $OSNAME. An OS missing here has
# no motd known, so collect returns undef and Config.pm's plan fails.
# Config.pm reads this too, so the file reported is the file written.
#
# On FreeBSD 13 and later, /var/run/motd, what is shown at login, is
# built from /etc/motd.template at boot or by `service motd restart`.
# The template is the file to read and write, and Config.pm restarts
# motd after writing it so the change shows without a reboot.
our %PATHS = (
	linux   => '/etc/motd',
	freebsd => '/etc/motd.template',
);

=head1 SYNOPSIS

    use System::InvAndConf::Motd::Inventory::Message;

    my $message = System::InvAndConf::Motd::Inventory::Message->collect;
    # { path => '/etc/motd', lines => 2, sha256 => '...', text => "Authorized use only.\nCall x1234.\n" }

=head1 METHODS

=head2 collect

Reads the motd and returns a hash ref of...

- path :: The file it was read from.

- text :: What it says, as is.

- lines :: How many newlines it has, so a last line without one is not
counted.

- sha256 :: The SHA-256 of the text, in hex. An agent reporting many
hosts can compare this rather than the whole text.

Returns undef if the OS is neither Linux nor FreeBSD, or the file is
missing or unreadable. Returning undef, rather than an empty hash, is
what makes L<System::InvAndConf::Area/collect_parts> list
C<motd.message> as skipped, so a host without a motd is not mistaken
for one with an empty motd.

The file is read via L<System::InvAndConf::Util/read_raw>, which puts
C<$System::InvAndConf::Util::ROOT> in front of the path. Tests set that
to a temp dir to read a made-up motd.

Called by C<collect_parts> as a class method, with every option the
area was collected with. Only this one is used...

- os :: The OS to read it for, as C<$OSNAME> gives it. Default :: this
system's

    my $message = System::InvAndConf::Motd::Inventory::Message->collect( os => 'freebsd' );
    # { path => '/etc/motd.template', ... }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $path = $PATHS{ $opts{os} // $OSNAME };
	return undef if !defined($path);
	my $text = System::InvAndConf::Util::read_raw($path);
	return undef if !defined($text);

	return {
		path   => $path,
		text   => $text,
		lines  => scalar( () = $text =~ /\n/g ),
		sha256 => sha256_hex($text),
	};
} ## end sub collect

1;
