#!/usr/bin/env perl
use v5.40;
use File::Spec ();
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Archive::Tar ();
use Xeno;
use Xeno::ABI;
use Xeno::Fetch;
use Xeno::Provider::Github;
use Xeno::Spec;
use Xeno::Store;
#
sub fake_release_json ($tarball_url) {
    return Xeno::Util::encode_json(
        [   {   draft    => 0,
                tag_name => 'v1.2.3',
                html_url => 'https://github.com/acme/tool/releases/v1.2.3',
                assets   => [
                    { name => 'tool-v1.2.3-linux-x86_64.tar.gz', browser_download_url => $tarball_url },
                    { name => 'tool-v1.2.3-windows-x64.zip',     browser_download_url => 'file:///unused.zip' },
                    { name => 'tool-v1.2.3-source.tar.gz',       browser_download_url => 'file:///source.tar.gz' }
                ]
            }
        ],
        utf8 => true
    );
}
#
sub make_tarball ($dir) {
    my $tar = Archive::Tar->new;
    $tar->add_data( 'tool-1.2.3/bin/tool',             "#!/bin/sh\necho tool\n", { mode => 0755 } );
    $tar->add_data( 'tool-1.2.3/share/doc/readme.txt', "docs\n",                 { mode => 0644 } );
    my $path = File::Spec->catfile( $dir, 'tool.tar.gz' );
    $tar->write( $path, Archive::Tar::COMPRESS_GZIP ) or die 'tar write failed';
    return $path;
}
#
{

    package FakeHTTP {
        sub new { bless { body => $_[1], seen => [] }, $_[0] }

        sub get {
            my ( $self, $url ) = @_;
            push $self->{seen}->@*, $url;
            return { success => 1, status => 200, content => $self->{body} };
        }
    }
}
#
subtest 'score_asset selects platform assets and rejects sources' => sub {
    my $p   = Xeno::Provider::Github->new;
    my $win = Xeno::ABI->parse('windows-x64-msvc');
    my $lin = Xeno::ABI->parse('linux-x64-gnu');
    my $mac = Xeno::ABI->parse('macosx-arm64');
    is $p->score_asset( 'tool-v1.2.3-windows-x64.zip',     $win ) > 0,  1, 'windows asset accepted';
    is $p->score_asset( 'tool-v1.2.3-linux-x86_64.tar.gz', $win ),     -1, 'linux asset rejected on windows';
    is $p->score_asset( 'tool-v1.2.3-linux-x86_64.tar.gz', $lin ) > 0,  1, 'linux asset accepted';
    is $p->score_asset( 'tool-v1.2.3-darwin-arm64.tar.gz', $mac ) > 0,  1, 'macos arm64 asset accepted';
    is $p->score_asset( 'tool-v1.2.3-source.tar.gz',       $lin ),     -1, 'source archive rejected';
    is $p->score_asset( 'checksums.txt',                   $lin ),     -1, 'checksum file rejected';
    is $p->score_asset( 'tool-v1.2.3-linux-x86_64.tar.gz', $win ),     -1, 'wrong OS disqualified';
};
#
subtest 'info picks newest compatible release and asset' => sub {
    my $tmp  = tempdir( CLEANUP => 1 );
    my $tar  = make_tarball($tmp);
    my $http = FakeHTTP->new( fake_release_json("file://$tar") );
    my $p    = Xeno::Provider::Github->new( http_client => $http );
    my $spec = Xeno::Spec->parse('github::acme/tool');
    my $info = $p->info( $spec, abi => Xeno::ABI->parse('linux-x64-gnu') );
    isa_ok $info, 'Xeno::Receipt';
    is $info->name,    'acme/tool', 'receipt name is owner/repo';
    is $info->version, '1.2.3',     'version derived from tag';
    like $http->{seen}[0], qr{api\.github\.com/repos/acme/tool/releases}, 'GitHub releases API queried';
    my $none = $p->info( Xeno::Spec->parse('github::acme/tool@>=9'), abi => Xeno::ABI->parse('linux-x64-gnu') );
    is $none, undef, 'unsatisfied constraint returns undef';
    my $nomatch = $p->info( Xeno::Spec->parse('github::acme/tool'), abi => Xeno::ABI->parse('freebsd-x64') );
    is $nomatch, undef, 'no compatible asset returns undef';
};
#
subtest 'install downloads, extracts, and promotes into the store' => sub {
    my $tmp   = tempdir( CLEANUP => 1 );
    my $tar   = make_tarball($tmp);
    my $http  = FakeHTTP->new( fake_release_json("file://$tar") );
    my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $fetch = Xeno::Fetch->new( offline  => 0, http_client => $http );
    my $p     = Xeno::Provider::Github->new( http_client => $http, store => $store, fetch => $fetch );
    my $abi   = Xeno::ABI->parse('linux-x64-gnu');
    my $spec  = Xeno::Spec->parse('github::acme/tool@1.2.3');
    my $r     = $p->install( $spec, abi => $abi );
    isa_ok $r, 'Xeno::Receipt';
    is $r->provider, 'github', 'receipt provider recorded';
    is $r->kind,     'binary', 'receipt kind is binary';
    is $r->version,  '1.2.3',  'receipt version';
    ok -d $r->prefix, 'slot directory exists';
    my @bins = $r->bin_dirs;
    is scalar(@bins), 1, 'one bin dir recorded';
    ok -f File::Spec->catfile( $bins[0], 'tool' ), 'executable extracted into bin dir';
    is scalar( grep { $_->{receipt}->digest eq $r->digest } $store->list_installed ), 1, 'slot discoverable in store';
    ok( !-d File::Spec->catdir( $store->work_root, substr( $r->digest, 0, 12 ) ), 'work directory cleaned up' );
    my $again = $p->install( $spec, abi => $abi );
    is $again->prefix, $r->prefix, 'reinstall reuses promoted slot';
};
#
subtest 'Xeno->install dispatches github:: specs through the provider' => sub {
    my $tmp  = tempdir( CLEANUP => 1 );
    my $tar  = make_tarball($tmp);
    my $json = fake_release_json("file://$tar");
    no warnings 'redefine';
    local *Xeno::Provider::Github::_fetch_releases = sub { Xeno::Util::decode_json( $json, utf8 => true ) };
    my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $xeno  = Xeno->new(
        store      => $store,
        target_abi => Xeno::ABI->parse('linux-x64-gnu'),
        host_abi   => Xeno::ABI->parse('linux-x64-gnu'),
        no_system  => true,
        repo_dir   => ''
    );
    my $r = $xeno->install('github::acme/tool@1.2.3');
    isa_ok $r, 'Xeno::Receipt';
    is $r->name,                                               'acme/tool', 'resolver installed github spec';
    is $r->provider,                                           'github',    'provider recorded on receipt';
    is scalar( grep { $_->name eq 'acme/tool' } $xeno->list ), 1,           'receipt listed from store';
};
#
done_testing;
