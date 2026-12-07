use v5.36;
use Archive::Tar;
use Test::More;
my $file = shift // die "Usage: perl tools/check-dist.pl archive.tar.gz\n";
my $tar = Archive::Tar->new($file, 1);
my @files = $tar->list_files;
my $prefix = 'PXDE-DesktopEntry-0.001/';
my %actual = map { s{\A\Q$prefix\E}{}r => 1 } grep { !m{/$} } @files;
my $manifest = $tar->get_content($prefix . 'MANIFEST') // die 'No archive MANIFEST';
my %expected = map { (split /\s+/, $_)[0] => 1 } grep { /\S/ } split /\n/, $manifest;
is_deeply([sort keys %actual], [sort keys %expected], 'archive exactly matches its manifest');
ok(!grep(m{(?:\A|/)(?:\.git|blib|MYMETA\.[^/]+|Makefile|pm_to_blib)(?:/|\z)}, keys %actual), 'no build or checkout debris');
for (qw(Makefile.PL LICENSE README.md Changes META.json META.yml lib/PXDE/DesktopEntry.pm lib/PXDE/DesktopEntry/Catalog.pm)) {
    ok($actual{$_}, "archive contains $_");
}
done_testing;
