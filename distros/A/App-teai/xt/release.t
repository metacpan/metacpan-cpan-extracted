use v5.36;
use Test::More;
use File::Find;
use ExtUtils::Manifest qw(manifind maniread maniskip);

my @pm;
find({ wanted => sub { push @pm, $_ if /\.pm\z/ }, no_chdir => 1 }, 'lib');
my %version;
for my $f (sort @pm) {
    open my $fh, '<', $f or die "$f: $!";
    while (<$fh>) {
        if (/^our \$VERSION = '([^']+)';/) { $version{$f} = $1; last }
    }
}
my %seen = map { $_ => 1 } values %version;
is scalar(keys %version), scalar(@pm), 'every module declares a $VERSION';
is scalar(keys %seen), 1, 'one $VERSION across all modules' or diag explain \%version;
my ($version) = keys %seen;

open my $load, '<', 't/00-load.t' or die "t/00-load.t: $!";
my ($loaded) = join('', <$load>) =~ /VERSION,\s*'([^']+)'/;
is $loaded, $version, 't/00-load.t expects the same version';

open my $ch, '<', 'Changes' or die "Changes: $!";
my ($head) = grep { /^\d/ } <$ch>;
chomp $head;
like $head, qr/^\Q$version\E(?:\s|\z)/, 'first Changes entry matches the version';

my $manifest = maniread('MANIFEST');
my $tree = manifind();
my $skip = maniskip('MANIFEST.SKIP');
delete @$tree{ grep { $skip->($_) } keys %$tree };
is_deeply [ grep { !exists $tree->{$_} } sort keys %$manifest ], [], 'every MANIFEST entry exists';
is_deeply [ grep { !exists $manifest->{$_} } sort keys %$tree ], [], 'every file of the tree is in MANIFEST';

SKIP: {
    eval { require Pod::Text; 1 } or skip 'Pod::Text required', 1;
    my $text;
    my $parser = Pod::Text->new;
    $parser->output_string(\$text);
    $parser->parse_file('lib/App/teai.pm');
    open my $rd, '<', 'README' or die "README: $!";
    is do { local $/; <$rd> }, $text, 'README equals pod2text of lib/App/teai.pm';
}

done_testing;
