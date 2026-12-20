use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Data::IntervalTree::Shared;

{
    package CountFetch;
    sub TIESCALAR { my ($c, $v) = @_; bless {v => $v, n => 0}, $c }
    sub FETCH { $_[0]{n}++; $_[0]{v} }
    sub STORE { $_[0]{v} = $_[1] }
}

sub counted {
    my $v = shift;
    tie my $s, 'CountFetch', $v;
    return (\$s, tied $s);
}

my $class = 'Data::IntervalTree::Shared';
my $dir = tempdir(CLEANUP => 1);

{
    my $tree = $class->new(undef, 4);
    my ($id, $t) = counted(77);
    is $tree->add(1, 2, $$id), 0, 'add with a tied id';
    is $t->{n}, 1, 'add fetches a tied id once';
    is_deeply [$tree->stab(1)], [{id => 77, lo => 1, hi => 2}], 'tied id stored';
}

{
    my ($mode, $t) = counted(0600);
    my $tree = $class->new("$dir/mode.it", 4, $$mode);
    is $t->{n}, 1, 'new fetches a tied mode once';
}

{
    my ($path, $t) = counted("$dir/path.it");
    my $tree = $class->new($$path, 4);
    is $t->{n}, 1, 'new fetches a tied path once';
    $tree->freeze;
    undef $tree;
    my ($ro, $rt) = counted("$dir/path.it");
    $class->new_readonly($$ro);
    is $rt->{n}, 1, 'new_readonly fetches a tied path once';
    my ($un, $ut) = counted("$dir/path.it");
    $class->unlink($$un);
    is $ut->{n}, 1, 'class unlink fetches a tied path once';
    ok !-e "$dir/path.it", 'class unlink removed the file';
}

{
    my ($name, $t) = counted('magic');
    my $tree = $class->new_memfd($$name, 4);
    is $t->{n}, 1, 'new_memfd fetches a tied name once';
}

{
    package DyingClass;
    our @ISA = ('Data::IntervalTree::Shared');
    our $calls = 0;
    use overload '""' => sub { die "stringify\n" if ++$calls > 1; 'DyingClass' }, fallback => 1;
}

sub fds { opendir my $d, '/proc/self/fd' or return -1; scalar grep !/^\./, readdir $d }
sub maps { open my $m, '<', '/proc/self/maps' or return -1; my @l = <$m>; scalar @l }

SKIP: {
    skip 'no /proc', 6 unless -d '/proc/self/fd';
    my $obj = bless \(my $null = 0), 'DyingClass';
    my $donor = $class->new_memfd('donor', 4);
    my %ctor = (
        new_memfd   => sub { $obj->new_memfd('leak', 4) },
        new_from_fd => sub { $obj->new_from_fd($donor->memfd) },
        new         => sub { $obj->new(undef, 4) },
    );
    for my $name (sort keys %ctor) {
        my ($f0, $m0) = (fds(), maps());
        for (1 .. 5) {
            local $DyingClass::calls = 0;
            eval { $ctor{$name}->() };
        }
        like $@, qr/stringify/, "$name: dying class stringify propagates";
        ok fds() <= $f0 && maps() <= $m0, "$name: dying class stringify releases the handle";
    }
}

done_testing;
