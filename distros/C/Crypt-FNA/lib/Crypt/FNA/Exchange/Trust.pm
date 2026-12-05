# Part of Crypt::FNA. Copyright Mario Rossano. See LICENSE.
package Crypt::FNA::Exchange::Trust;

use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA qw(sha256_hex);
use Fcntl qw(O_RDONLY O_NOFOLLOW O_NONBLOCK S_ISDIR S_ISREG);
use File::Spec ();
use File::Temp ();

# One local contact, one immutable pin. Nothing received from the network
# selects a filename or supplies the name of a contact.
sub new {
    my ($class, $config, $fingerprint) = @_;
    my %allowed = map { $_ => 1 } qw(directory peer_id peer_hello accept_first expected_public_key);
    for my $name (keys %$config) {
        croak "Unknown tofu option: $name" unless $allowed{$name};
    }
    my ($id, $dir, $accept) = @{$config}{qw(peer_id directory accept_first)};
    croak 'Invalid local TOFU peer_id' unless defined($id) && !ref($id)
        && $id =~ /\A[A-Za-z0-9][A-Za-z0-9_.:@%\[\]-]{0,254}\z/;
    croak 'Invalid TOFU directory' unless defined($dir) && !ref($dir)
        && length($dir) && $dir !~ /[\x00-\x1f\x7f]/;
    croak 'accept_first must be a callback' if defined($accept) && ref($accept) ne 'CODE';
    $dir = File::Spec->rel2abs($dir);
    mkdir($dir, 0700) or $!{EEXIST} or croak "Cannot create TOFU directory $dir: $!";
    my @dir_stat = lstat($dir);
    croak "Expected a private TOFU directory owned by this user: $dir"
        unless @dir_stat && S_ISDIR($dir_stat[2]) && $dir_stat[4] == $> && !($dir_stat[2] & 0077);
    my $self = bless {
        id => $id, dir => $dir, pin => $fingerprint, accept => $accept,
        file => File::Spec->catfile($dir, sha256_hex($id) . '.pin'),
    }, $class;
    $self->_matches_saved;
    return $self;
}

# Return false only for a genuinely new contact. A broken, unreadable or
# changed pin must never be mistaken for an invitation to enroll a peer.
sub _matches_saved {
    my ($self) = @_;
    my $path = $self->{file};
    my $fh;
    unless (sysopen($fh, $path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)) {
        return 0 if $!{ENOENT} && !$self->{seen};
        croak "Cannot read saved TOFU pin $path: $!";
    }
    my @s = stat($fh);
    croak "Unsafe TOFU pin file: $path" unless @s && S_ISREG($s[2])
        && $s[4] == $> && !($s[2] & 0077) && $s[7] <= 512;
    my $n = read($fh, my $entry, 513);
    croak "Cannot read TOFU pin $path: $!" unless defined($n);
    close($fh) or croak "Cannot close TOFU pin $path: $!";
    my ($saved) = $entry =~ /\AFNA-TOFU-1\t\Q$self->{id}\E\t(SHA256:[0-9a-f]{64})\n\z/;
    croak "Malformed TOFU pin for $self->{id}: $path" unless defined $saved;
    croak "TOFU key changed for $self->{id}\nSaved: $saved\nReceived: $self->{pin}\nPin file: $path\n"
        unless $saved eq $self->{pin};
    $self->{seen} = 1;
    return 1;
}

sub approve {
    my ($self) = @_;
    unless ($self->_matches_saved) {
        my $callback = $self->{accept};
        my ($id, $pin) = @{$self}{qw(id pin)};
        croak "First contact not accepted for $self->{id} ($self->{pin})"
            unless $callback && $callback->($id, $pin);
    }
    $self->{approved} = 1;
}

sub commit {
    my ($self) = @_;
    croak 'TOFU contact has not been approved' unless $self->{approved};
    return if $self->_matches_saved;
    local $\;
    my $tmp = File::Temp->new(TEMPLATE => '.pending-XXXXXXXX', DIR => $self->{dir}, UNLINK => 1);
    binmode $tmp, ':raw';
    print {$tmp} "FNA-TOFU-1\t$self->{id}\t$self->{pin}\n" or croak "Cannot write TOFU pin: $!";
    close($tmp) or croak "Cannot close temporary TOFU pin: $!";
    # link(2) publishes the complete file atomically and cannot replace a
    # concurrent winner. Identical first contacts may both succeed.
    return if link($tmp->filename, $self->{file});
    croak "Cannot publish TOFU pin $self->{file}: $!" unless $!{EEXIST};
    $self->_matches_saved or croak "Concurrent change to TOFU pin $self->{file}";
}

1;
