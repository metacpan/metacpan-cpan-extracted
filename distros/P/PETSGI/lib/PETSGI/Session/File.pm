package PETSGI::Session::File;

use strict;
use warnings;

use Digest::SHA qw(sha256_hex);
use File::Path qw(make_path);
use File::Spec;
use Fcntl qw(:flock);
use JSON::PP qw(decode_json encode_json);
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;
    my $root = $args{root} || die "session root required\n";
    make_path($root) unless -d $root;

    my %self = (
        root         => $root,
        token_length => defined $args{token_length} ? 0 + $args{token_length} : 12,
    );
    return baptise \%self, $class, qw(root token_length);
}

sub identify {
    my ($self, $username) = @_;
    $username = '' unless defined $username;
    $username =~ s/^\s+|\s+$//g;
    die "username required\n" unless length $username;

    my $token = substr sha256_hex(join "\0", $username, time, $$, rand(), {}),
        0, $self->token_length;
    my $data = {
        token      => $token,
        username   => $username,
        created_at => time,
        updated_at => time,
        state      => {},
    };
    $self->_write($token, $data);
    return $token;
}

sub username {
    my ($self, $token) = @_;
    my $data = $self->_read($token) or return;
    return $data->{username};
}

sub get {
    my ($self, $token, $name) = @_;
    my $data = $self->_read($token) or return;
    return $data->{state}{$name};
}

sub set {
    my ($self, $token, $name, $value) = @_;
    my $data = $self->_read($token)
        or die "unknown session token\n";
    $data->{state}{$name} = $value;
    $data->{updated_at} = time;
    $self->_write($token, $data);
    return $value;
}

sub _path {
    my ($self, $token) = @_;
    return unless defined $token && $token =~ /\A[0-9a-f]+\z/i;
    return File::Spec->catfile($self->root, lc($token) . '.json');
}

sub _read {
    my ($self, $token) = @_;
    my $path = $self->_path($token) or return;
    return unless -f $path;
    open my $fh, '<', $path or return;
    flock($fh, LOCK_SH) or do { close $fh; return };
    local $/;
    my $json = <$fh>;
    close $fh;
    return eval { decode_json($json) };
}

sub _write {
    my ($self, $token, $data) = @_;
    my $path = $self->_path($token) or die "invalid session token\n";
    my $lock_path = "$path.lock";
    open my $lock, '>>', $lock_path or die "open $lock_path: $!\n";
    flock($lock, LOCK_EX) or die "lock $lock_path: $!\n";

    my $tmp = "$path.$$";
    open my $fh, '>', $tmp or die "open $tmp: $!\n";
    print {$fh} encode_json($data) or die "write $tmp: $!\n";
    close $fh or die "close $tmp: $!\n";
    rename $tmp, $path or die "rename $tmp to $path: $!\n";
    close $lock;
    return 1;
}

1;
