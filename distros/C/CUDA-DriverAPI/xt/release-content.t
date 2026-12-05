use v5.40;
use Test2::V0;
use File::Spec;
use FindBin;

# Checks what would be uploaded to CPAN. `minil test --release` and
# `minil release` run this inside the distribution's build directory, which
# holds exactly the files of the tarball (MANIFEST).
skip_all 'release test (set RELEASE_TESTING)' unless $ENV{RELEASE_TESTING};

my $root = File::Spec->catdir($FindBin::Bin, File::Spec->updir);
chdir $root or die "$root: $!";
skip_all 'not a distribution directory (no MANIFEST)' unless -f 'MANIFEST';

my @files = do {
    open my $fh, '<', 'MANIFEST' or die "MANIFEST: $!";
    grep { length } map { chomp; s/\s.*//r } <$fh>;
};

subtest 'only the expected files are shipped' => sub {
    my $expected = qr{\A(?:
          (?:lib|t|xt|eg|author|builder)/.+
        | Build\.PL | Changes | CONTRIBUTING\.md | LICENSE | MANIFEST | META\.json | META\.yml
        | README\.md | cpanfile | minil\.toml
    )\z}x;
    my @unexpected = grep { !/$expected/ } @files;
    is \@unexpected, [], 'no files outside the usual places';

    my @private = grep { m{(?:\A|/)(?:\.env|\.pause|AGENTS\.md|CLAUDE\.md|.*\.(?:pem|key|tar\.gz))\z} } @files;
    is \@private, [], 'no credentials, agent instructions or archives';
};

subtest 'no Japanese text' => sub {
    open my $check, '-|', $^X, 'author/check-english.pl', @files or die "author/check-english.pl: $!";
    my $output = do { local $/; <$check> }
        // '';
    close $check;
    is $?,      0,  'author/check-english.pl passes' or diag $output;
    is $output, '', 'nothing reported';
};

subtest 'no secrets' => sub {
    my $gitleaks = (grep { -x "$_/gitleaks" } File::Spec->path)[0];
    skip_all 'gitleaks is not installed' unless $gitleaks;
    my $output = `"$gitleaks/gitleaks" dir --no-banner --redact . 2>&1`;
    is $?, 0, 'gitleaks finds no secrets in the distribution' or diag $output;
};

done_testing;
