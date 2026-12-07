use v5.36;
use Test::More;
use Math::Rmath ();
use JSON::PP qw(decode_json);
use CPAN::Meta::Validator;
use Pod::Simple::Checker;
use File::Find qw(find);
use version ();

sub contents ($path) {
    open my $f,'<',$path or die "$path: $!";
    local $/;
    return <$f>;
}
my $release = $Math::Rmath::VERSION;
ok(version::is_strict($release),'strict Perl release version');
like($release,qr/\A\d+\.\d{2}\z/,'two-place decimal release version');
unlike($release,qr/_/,'not an underscore developer release');
my $meta = decode_json(contents('MYMETA.json'));
my $validator = CPAN::Meta::Validator->new($meta);
ok($validator->is_valid,'CPAN metadata validates') or diag(join "\n",$validator->errors);
is($meta->{name},'Math-Rmath','CPAN distribution name');
is($meta->{version},$release,'metadata and loaded XS version match');
is($meta->{release_status},'stable','normal PAUSE release indexing status');
is_deeply($meta->{author},['Dr Suman Khanal'],'binding author');
is_deeply($meta->{license},['gpl_2'],'declared GPL license');
is($meta->{prereqs}{runtime}{requires}{perl},'5.036','minimum Perl version');
for my $module (qw(ExtUtils::MakeMaker)) {
    ok(exists $meta->{prereqs}{configure}{requires}{$module},"configure prerequisite $module");
}
ok(exists $meta->{prereqs}{build}{requires}{'ExtUtils::ParseXS'},'declared XS generation tool');
for my $module (qw(Test::More ExtUtils::CBuilder CPAN::Meta Pod::Simple Archive::Tar
                   IO::Zlib JSON::PP File::Temp Digest::SHA)) {
    ok(exists $meta->{prereqs}{test}{requires}{$module},"test prerequisite $module");
}
for my $entry (
    ['README.md',"**Version:** $release"],
    ['docs/API.md',"**Module:** Math::Rmath $release"],
    ['docs/DESIGN.md',"**Scope:** Perl distribution $release"],
    ['CONTRIBUTION.md',"**Current release preparation:** $release"],
) {
    my ($path,$label) = @$entry;
    like(contents($path),qr/^\Q$label\E\b/m,"current version heading in $path");
}
like(contents('Changes'),qr/^\Q$release\E\s+\d{4}-\d{2}-\d{2}\s*$/m,
    'dated release entry');
for my $path ('AUTHORS','COPYING','MANIFEST','USAGE.md','docs/RELEASING.md',
              'CONTRIBUTION.md',"docs/RELEASE-$release.md") {
    ok(-s $path,"release contains $path");
}
like(contents('README.md'),qr/\QCONTRIBUTION.md\E/,'README links contributor guide');
my @modules;
find(sub { push @modules,$File::Find::name if /\.pm\z/ },'lib');
for my $path (@modules) {
    my $pod = Pod::Simple::Checker->new;
    my $diagnostics = '';
    $pod->output_string(\$diagnostics);
    $pod->parse_file($path);
    ok(!$pod->any_errata_seen,"POD syntax in $path") or diag($diagnostics);
}
done_testing;
