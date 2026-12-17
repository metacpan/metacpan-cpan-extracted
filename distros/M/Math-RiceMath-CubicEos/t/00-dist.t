package main;

use strict;
use warnings;

use Test2::V0;
use CPAN::Meta            ();
use CPAN::Meta::Validator ();
use version 0.77          ();
use Carp                  qw( croak );
use English               qw( -no_match_vars );
use File::Find            qw( find );
use FindBin               qw( $Bin );
use Cwd                   qw( abs_path );

my $dist = abs_path "$Bin/..";
chdir $dist or croak "Cannot enter $dist: $OS_ERROR";

open my $manifest, '<', 'MANIFEST' or croak "Cannot read MANIFEST: $OS_ERROR";
my @listed = <$manifest>;
chomp @listed;
s/\s+.*\z//xms for @listed;
my $meta      = qr{(?:META[.](?:yml|json)|MYMETA[.].*)}xms;
my $built     = qr{(?:Makefile|Makefile[.]old|pm_to_blib|blib/.*)}xms;
my $generated = qr{\A(?:$meta|$built)\z}xms;
@listed = sort grep { !m{$generated}xms } @listed;
close $manifest or croak "Cannot close MANIFEST: $OS_ERROR";
my @files;
find(
    sub {
        return if !-f $_;
        my $path = $File::Find::name;
        $path =~ s{\A[.]/}{}xms;
        return if $path =~ m{$generated}xms;
        push @files, $path;
    },
    '.'
);
is \@listed, [ sort @files ], 'MANIFEST lists every dist file exactly once';
for my $file (@listed) {
    ok -f $file, "MANIFEST entry exists: $file";
}

require Math::RiceMath::CubicEos;
pass 'module loads';
ok version::is_strict($Math::RiceMath::CubicEos::VERSION), 'version is strict';
if ( -f '../Cargo.toml' ) {
    open my $cargo, '<', '../Cargo.toml' or croak "Cannot read Cargo.toml: $OS_ERROR";
    my ($version) = map { /\Aversion\s*=\s*"([^"]+)"/xms ? $1 : () } <$cargo>;
    close $cargo or croak "Cannot close Cargo.toml: $OS_ERROR";
    ( my $have = $Math::RiceMath::CubicEos::VERSION ) =~ s/\Av//xms;
    is $have, $version, 'version matches Cargo.toml';
}
is scalar @Math::RiceMath::CubicEos::EXPORT_OK, 74, 'the 37 functions and their f32 twins';

if ( -f '../Cargo.toml' ) {
    my $workflow = '../.github/workflows/cpan.yml';
    ok -f $workflow, 'CPAN workflow exists';
    if ( -f $workflow ) {
        open my $workflow_fh, '<', $workflow or croak "Cannot read $workflow: $OS_ERROR";
        local $INPUT_RECORD_SEPARATOR = undef;
        my $workflow_text = <$workflow_fh>;
        close $workflow_fh or croak "Cannot close $workflow: $OS_ERROR";
        like $workflow_text, qr/tags:\s*\['v\*',\s*'perl-v\*'\]/xms,
            'workflow includes both release tag patterns';
        like $workflow_text, qr/^\s*workflow_dispatch:\s*$/xms,
            'workflow supports manual test runs';
        like $workflow_text, qr/^\s*environment:\s*cpan\s*$/xms,
            'publish job uses the cpan environment';
        like $workflow_text, qr{fastapi[.]metacpan[.]org/v1/release/Math-RiceMath-CubicEos-}xms,
            'publish job checks MetaCPAN for an existing release';
        my $push_event = qr/if:\s*github[.]event_name\s*==\s*'push'/xms;
        my $v_tag      = qr/startsWith\(github[.]ref,\s*'refs\/tags\/v'\)/xms;
        my $perl_tag   = qr/startsWith\(github[.]ref,\s*'refs\/tags\/perl-v'\)/xms;
        like $workflow_text, qr/$push_event.*?$v_tag.*?$perl_tag/xs,
            'publish job requires a tagged push';
        my $upload = qr/run:\s*cpan-upload/xms;
        my $user   = qr/-u\s+"\$PAUSE_USER"/xms;
        my $pass   = qr/-p\s+"\$PAUSE_PASSWORD"/xms;
        like $workflow_text, qr/$upload.*?$user.*?$pass/xs,
            'workflow uploads with the PAUSE credentials';
    }
}

# Given generated release metadata, it validates as meta-spec 2 with the CPAN fields.
if ( -f 'META.json' ) {
    my $release_meta = CPAN::Meta->load_file('META.json');
    my $data         = $release_meta->as_struct;
    my $validator    = CPAN::Meta::Validator->new($data);
    ok $validator->is_valid, 'META.json validates' or diag [ $validator->errors ];
    is $data->{'meta-spec'}{version}, 2,                       'metadata uses meta-spec 2';
    is $data->{author}, ['Kevin J. Rice <info@ricemath.com>'], 'metadata names the author';
    my %licences = map { $_ => 1 } @{ $data->{license} };
    is [ sort keys %licences ], [qw( apache_2_0 mit )], 'metadata has both licences';
    is $data->{resources}{homepage},
        'https://github.com/ricemath/ricemath-cubic-eos/blob/HEAD/docs/perl.md', 'homepage';
    is $data->{resources}{repository},
        {
        type => 'git',
        url  => 'https://github.com/ricemath/ricemath-cubic-eos.git',
        web  => 'https://github.com/ricemath/ricemath-cubic-eos',
        },
        'repository';
    is $data->{resources}{bugtracker}{web},
        'https://github.com/ricemath/ricemath-cubic-eos/issues', 'bugtracker';
}

done_testing;

1;
