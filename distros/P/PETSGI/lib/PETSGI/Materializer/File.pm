package PETSGI::Materializer::File;

use strict;
use warnings;

use Digest::SHA qw(sha256_hex);
use File::Path qw(make_path);
use File::Spec;
use Fcntl qw(:flock);
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;

    my $root = $args{root} || File::Spec->catdir(File::Spec->tmpdir, 'petsgi-cache');
    make_path($root) unless -d $root;

    my %self = (
        root => $root,
        ttl  => defined $args{ttl} ? 0 + $args{ttl} : 30,
    );
    return baptise \%self, $class, qw(root ttl);
}

sub get_or_create {
    my ($self, %args) = @_;

    my $create = $args{create};
    die "materializer create callback required\n" unless ref($create) eq 'CODE';

    my $digest = sha256_hex(defined $args{key} ? $args{key} : '');
    my $path = File::Spec->catfile($self->root, "$digest.bin");
    my $lock_path = File::Spec->catfile($self->root, "$digest.lock");

    open my $lock, '>>', $lock_path or die "open $lock_path: $!\n";
    flock($lock, LOCK_EX) or die "lock $lock_path: $!\n";

    my $fresh_enough = -f $path
        && (!$self->ttl || time - (stat($path))[9] <= $self->ttl);

    if ($args{refresh} || !$fresh_enough) {
        my $bytes = $create->();
        $bytes = '' unless defined $bytes;
        my $tmp = "$path.$$";
        open my $fh, '>:raw', $tmp or die "open $tmp: $!\n";
        print {$fh} $bytes or die "write $tmp: $!\n";
        close $fh or die "close $tmp: $!\n";
        rename $tmp, $path or die "rename $tmp to $path: $!\n";
    }

    open my $fh, '<:raw', $path or die "open $path: $!\n";
    local $/;
    my $bytes = <$fh>;
    close $fh;
    close $lock;

    return defined $bytes ? $bytes : '';
}

1;
