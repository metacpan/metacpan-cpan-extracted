use FindBin;
use lib "$FindBin::Bin/lib";
use Test2AndUtils;
use File::Temp;
use CPAN::InGit;
use CPAN::InGit::ArchiveTree;
use Git::Raw;
use Scalar::Util ();
use v5.36;

#subtest version_checks => sub {
#   for (
#      [ '1'                  => [ '>=', '1' ] ],
#      [ '1.1'                => [ '>=', '1.1' ] ],
#      [ '1.01_01'            => [ '>=', '1.01_01' ] ],
#      [ '>1'                 => [ '>',  '1' ] ],
#      [ '<2'                 => [ '<',  '2' ] ],
#      [ '==20200101.1'       => [ '==', '20200101.1' ] ],
#      [ '>2,!=2.002,!=2.004' => [ '>', '2', '!=', '2.002', '!=', '2.004' ] ],
#   ) {
#      my ($str, $spec)= @$_;
#      is( CPAN::InGit::ArchiveTree->parse_version_requirement($str), $spec, "parse $str" );
#   }
#   
#   for (
#      [ '>1,>2'            => [ '>', '2' ] ],
#      [ '>=10.1,>=4.5,6'   => [ '>=', '10.1' ] ],
#      [ '==5.01_01,5,>4'   => [ '==', '5.01_01' ] ],
#   ) {
#      my ($str, $spec)= @$_;
#      is( CPAN::InGit::ArchiveTree->combine_version_requirements($str), $spec, "combine $str" );
#   }
#};

my $package_details_txt= <<'END';
File:         02packages.details.txt
URL:          http://www.cpan.org/modules/02packages.details.txt
Description:  Package names found in directory $CPAN/authors/id/
Columns:      package name, version, path
Intended-For: Automated fetch routines, namespace documentation.
Written-By:   PAUSE version 1.005
Line-Count:   9
Last-Updated: Wed, 19 Nov 2025 23:29:01 GMT

A1z::Html                          0.04  C/CE/CEEJAY/A1z-Html-0.04.tar.gz
A1z::HTML5::Template               0.22  C/CE/CEEJAY/A1z-HTML5-Template-0.22.tar.gz
A_Third_Package                   undef  C/CL/CLEMBURG/Test-Unit-0.13.tar.gz
AAA::Demo                         undef  J/JW/JWACH/Apache-FastForward-1.1.tar.gz
AAA::eBay                         undef  J/JW/JWACH/Apache-FastForward-1.1.tar.gz
AAAA                              undef  P/PR/PRBRENAN/Data-Table-Text-20210818.tar.gz
AAAA::Crypt::DH                    0.06  B/BI/BINGOS/AAAA-Crypt-DH-0.06.tar.gz
AAAA::Mail::SpamAssassin          0.002  S/SC/SCHWIGON/AAAA-Mail-SpamAssassin-0.002.tar.gz
AAAAAAAAA                          1.01  M/MS/MSCHWERN/AAAAAAAAA-1.01.tar.gz
END
my $AAAAAAAAA_meta= <<'END';
---
abstract: 'Aaaaaa aaaaa aa aaaaaa Aaaaa aaaa'
author:
  - 'Aaaaaaa A Aaaaaaa <schwern@pobox.com>'
build_requires: {}
configure_requires:
  A_Third_Package: 0.13
dynamic_config: 1
generated_by: 'Module::Build version 0.38, CPAN::Meta::Converter version 2.110930'
license: perl
meta-spec:
  url: http://module-build.sourceforge.net/META-spec-v1.4.html
  version: 1.4
name: AAAAAAAAA
provides:
  AAAAAAAAA:
    file: aaa/AAAAAAAAA.pm
    version: 1.00
resources:
  license: http://dev.perl.org/licenses/
version: 1.00
END

subtest package_details => sub {
   my $repodir= File::Temp->newdir(CLEANUP => $ENV{TEST_CPAN_MIRROR_INGIT_CLEANUP} // 1);
   my $git_repo= Git::Raw::Repository->init($repodir, 1); # new bare repo in tmpdir
   note "repo at $repodir";

   my $cpan_repo= CPAN::InGit->new(repo => $git_repo);
   my $mtree= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
   $mtree->set_path('modules/02packages.details.txt', \$package_details_txt);
   $mtree->set_path('cpan_ingit.json', \q{{"corelist_perl_version":"5.016","default_import_sources":[]}});
   $mtree->commit("Add Package List", create_branch => 'test');
   
   my $atree= CPAN::InGit::ArchiveTree->new(
      parent => $cpan_repo,
      branch => Git::Raw::Branch->lookup($git_repo, 'test', 1),
   );
   is( $atree, object {
      call config => { corelist_perl_version => '5.016', default_import_sources => [] };
      call corelist_perl_version  => '5.016';
      call default_import_sources => [];
      call package_details => {
         last_update => object { call epoch => 1763594941; },
         by_module   => {
            'A1z::Html'                => ['A1z::Html'               ,  '0.04',  'C/CE/CEEJAY/A1z-Html-0.04.tar.gz' ],
            'A1z::HTML5::Template'     => ['A1z::HTML5::Template'    ,  '0.22',  'C/CE/CEEJAY/A1z-HTML5-Template-0.22.tar.gz' ],
            'A_Third_Package'          => ['A_Third_Package'         ,  undef ,  'C/CL/CLEMBURG/Test-Unit-0.13.tar.gz' ],
            'AAA::Demo'                => ['AAA::Demo'               ,  undef ,  'J/JW/JWACH/Apache-FastForward-1.1.tar.gz' ],
            'AAA::eBay'                => ['AAA::eBay'               ,  undef ,  'J/JW/JWACH/Apache-FastForward-1.1.tar.gz' ],
            'AAAA'                     => ['AAAA'                    ,  undef ,  'P/PR/PRBRENAN/Data-Table-Text-20210818.tar.gz' ],
            'AAAA::Crypt::DH'          => ['AAAA::Crypt::DH'         ,  '0.06',  'B/BI/BINGOS/AAAA-Crypt-DH-0.06.tar.gz' ],
            'AAAA::Mail::SpamAssassin' => ['AAAA::Mail::SpamAssassin',  '0.002', 'S/SC/SCHWIGON/AAAA-Mail-SpamAssassin-0.002.tar.gz' ],
            'AAAAAAAAA'                => ['AAAAAAAAA'               ,  '1.01',  'M/MS/MSCHWERN/AAAAAAAAA-1.01.tar.gz' ],
         },
         by_dist     => {
            'C/CE/CEEJAY/A1z-Html-0.04.tar.gz' => [
               ['A1z::Html'               ,  '0.04',  'C/CE/CEEJAY/A1z-Html-0.04.tar.gz' ],
            ],
            'C/CE/CEEJAY/A1z-HTML5-Template-0.22.tar.gz' => [
               ['A1z::HTML5::Template'    ,  '0.22',  'C/CE/CEEJAY/A1z-HTML5-Template-0.22.tar.gz' ],
            ],
            'C/CL/CLEMBURG/Test-Unit-0.13.tar.gz' => [
               ['A_Third_Package'         ,  undef ,  'C/CL/CLEMBURG/Test-Unit-0.13.tar.gz' ],
            ],
            'J/JW/JWACH/Apache-FastForward-1.1.tar.gz' => [
               ['AAA::Demo'               ,  undef ,  'J/JW/JWACH/Apache-FastForward-1.1.tar.gz' ],
               ['AAA::eBay'               ,  undef ,  'J/JW/JWACH/Apache-FastForward-1.1.tar.gz' ],
            ],
            'P/PR/PRBRENAN/Data-Table-Text-20210818.tar.gz' => [
               ['AAAA'                    ,  undef ,  'P/PR/PRBRENAN/Data-Table-Text-20210818.tar.gz' ],
            ],
            'B/BI/BINGOS/AAAA-Crypt-DH-0.06.tar.gz' => [
               ['AAAA::Crypt::DH'         ,  '0.06',  'B/BI/BINGOS/AAAA-Crypt-DH-0.06.tar.gz' ],
            ],
            'S/SC/SCHWIGON/AAAA-Mail-SpamAssassin-0.002.tar.gz' => [
               ['AAAA::Mail::SpamAssassin',  '0.002', 'S/SC/SCHWIGON/AAAA-Mail-SpamAssassin-0.002.tar.gz' ],
            ],
            'M/MS/MSCHWERN/AAAAAAAAA-1.01.tar.gz' => [
               ['AAAAAAAAA'               ,  '1.01',  'M/MS/MSCHWERN/AAAAAAAAA-1.01.tar.gz' ],
            ]
         },
      };
      call [ get_module_version => 'AAAAAAAAA' ] => '1.01';
      call [ get_module_version => 'AAAA' ]      => '20210818';
      call [ get_module_version => 'AAA' ]       => F;
      call [ has_module => 'AAAAAAAAA' ]      => T;
      call [ has_module => 'AAAAAAAAA', 1 ]   => T;
      call [ has_module => 'AAAAAAAAA', 2 ]   => F;
      call [ has_module => 'AAAA' ]           => T;
      call [ has_module => 'AAAA', 0 ]        => T;
      call [ has_module => 'AAAA', 99999999 ] => F;
      call [ has_module => 'AAA' ]            => F;
   }, 'ArchiveTree' );
};

subtest import_modules => sub {
   my $repodir= File::Temp->newdir(CLEANUP => $ENV{TEST_CPAN_MIRROR_INGIT_CLEANUP} // 1);
   my $git_repo= Git::Raw::Repository->init($repodir, 1); # new bare repo in tmpdir
   note "repo at $repodir";

   my $cpan_repo= CPAN::InGit->new(repo => $git_repo);
   my $mtree= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
   $mtree->set_path('modules/02packages.details.txt', \$package_details_txt);
   $mtree->set_path('cpan_ingit.json', \'{}');
   $mtree->set_path('authors/id/M/MS/MSCHWERN/AAAAAAAAA-1.01.tar.gz', \'Pretend this is a TAR archive');
   $mtree->set_path('authors/id/M/MS/MSCHWERN/AAAAAAAAA-1.01.meta',   \$AAAAAAAAA_meta);
   $mtree->set_path('authors/id/C/CL/CLEMBURG/Test-Unit-0.13.tar.gz', \'Pretend this is also a TAR archive');
   $mtree->commit("Mock CPAN mirror", create_branch => 'www_cpan_org');

   $cpan_repo->create_archive_tree('my_app', default_import_sources => ['www_cpan_org']);
   my $atree= $cpan_repo->get_archive_tree('my_app');
   is( $atree->package_details,
      {
         last_update => T,
         by_module   => {},
         by_dist     => {},
      },
      'initial package-less tree'
   );
   
   $atree->import_modules({ AAAAAAAAA => '>=1'});
   is( $atree->get_path('authors/id/M/MS/MSCHWERN/AAAAAAAAA-1.01.tar.gz'),
      [ object { call content => 'Pretend this is a TAR archive'; }, 0100644 ],
      'Imported AAAAAAAAA-1.01.tar.gz'
   );
   ok( $atree->get_path('authors/id/M/MS/MSCHWERN/AAAAAAAAA-1.01.meta'),
      'Imported AAAAAAAAA-1.01.meta'
   );
   is( $atree->get_path('authors/id/C/CL/CLEMBURG/Test-Unit-0.13.tar.gz'),
      [ object { call content => 'Pretend this is also a TAR archive'; }, 0100644 ],
      'Imported C/CL/CLEMBURG/Test-Unit-0.13.tar.gz'
   );
   is( $atree->package_details,
      {
         last_update => T,
         by_module   => {
            'A_Third_Package'          => ['A_Third_Package'         ,  undef ,  'C/CL/CLEMBURG/Test-Unit-0.13.tar.gz' ],
            'AAAAAAAAA'                => ['AAAAAAAAA'               ,  '1.01',  'M/MS/MSCHWERN/AAAAAAAAA-1.01.tar.gz' ],
         },
         by_dist     => {
            'C/CL/CLEMBURG/Test-Unit-0.13.tar.gz' => [
               ['A_Third_Package'         ,  undef ,  'C/CL/CLEMBURG/Test-Unit-0.13.tar.gz' ],
            ],
            'M/MS/MSCHWERN/AAAAAAAAA-1.01.tar.gz' => [
               ['AAAAAAAAA'               ,  '1.01',  'M/MS/MSCHWERN/AAAAAAAAA-1.01.tar.gz' ],
            ]
         },
      },
      'package_details'
   );
};

subtest unsafe_author_paths => sub {
   my $repodir= File::Temp->newdir(CLEANUP => $ENV{TEST_CPAN_MIRROR_INGIT_CLEANUP} // 1);
   my $cpan_repo= CPAN::InGit->new(repo => Git::Raw::Repository->init($repodir, 1));
   # A mirror whose upstream refuses connections, so any request it makes is an error
   my $mtree= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
   $mtree->set_path('cpan_ingit.json', \'{"upstream_url":"http://127.0.0.1:1/","autofetch":1,"package_details_max_age":1e9}');
   $mtree->set_path('modules/02packages.details.txt', \$package_details_txt);
   $mtree->commit('Unreachable mirror', create_branch => 'mirror');
   my $mirror= $cpan_repo->get_archive_tree('mirror');
   isa_ok( $mirror, 'CPAN::InGit::MirrorTree' );

   like( dies { $mirror->fetch_upstream_file('authors/id/../../x') }, qr/Unsafe path/,
      'fetch_upstream_file refuses before making a request' );
   like( dies { $mirror->get_path('authors/id/A/../../../x') }, qr/Unsafe path/,
      'autofetch refuses' );
   like( dies { $mirror->get_distfile('../../x/Foo-1.0.tar.gz') }, qr/Unsafe path/,
      'get_distfile refuses' );
   like( dies { $mirror->index_distribution('../../Foo-1.0.tar.gz', { Foo => '1.0' }) },
      qr/Invalid author path/, 'index_distribution refuses ..' );
   like( dies { $mirror->index_distribution("A/AB/ABC/Foo 1.0.tar.gz", { Foo => '1.0' }) },
      qr/Invalid author path/, 'index_distribution refuses whitespace' );
   my $local= $cpan_repo->create_archive_tree('local');
   like( dies { $local->import_dist($mirror, '../../.git/config') }, qr/Unsafe path/,
      'import_dist refuses' );
};

subtest allowed_upstreams => sub {
   local @CPAN::InGit::allowed_upstreams= @CPAN::InGit::allowed_upstreams;
   is( \@CPAN::InGit::allowed_upstreams,
      [ map "https://$_/", qw( www.cpan.org cpan.org cpan.metacpan.org backpan.perl.org ) ],
      'default is the public CPAN by https' );
   my $repodir= File::Temp->newdir;
   # A user agent which records requests, then answers with the result of $respond
   my (@requested, $respond);
   my $ua= bless {}, 'MockUA';
   no warnings 'once';
   local *MockUA::get= sub ($self, $url) { push @requested, $url; $respond->($url) };
   my $repo= CPAN::InGit->new(repo => Git::Raw::Repository->init($repodir, 1), useragent => $ua);
   $repo->allowed_upstreams([ 'https://www.cpan.org/', 'https://darkpan.example.com/cpan/', 'http://Local.Example:8080' ]);
   my %expect= (
      'https://www.cpan.org/'                  => 1,
      'https://www.cpan.org'                   => 1,
      'HTTPS://WWW.CPAN.ORG/'                  => 1,
      'https://www.cpan.org:443/'              => 1,
      'http://www.cpan.org/'                   => 0,
      'https://www.cpan.org:8443/'             => 0,
      'https://www.cpan.org.other.example/'    => 0,
      'https://user@www.cpan.org/'             => 0,
      'https://www.cpan.org/?x='               => 0,
      'https://www.cpan.org/#x'                => 0,
      'https://darkpan.example.com/cpan/'      => 1,
      'https://darkpan.example.com/cpan/sub/'  => 1,
      'https://darkpan.example.com/cpanx/'     => 0,
      'https://darkpan.example.com/'           => 0,
      'http://local.example:8080/any/'         => 1,
      'http+unix://%2Ftmp%2Fexample.sock/'     => 0,
      'file:///tmp/'                           => 0,
      'ftp://www.cpan.org/'                    => 0,
      '//www.cpan.org/'                        => 0,
   );
   is( { map +($_ => $repo->is_allowed_upstream($_)? 1 : 0), keys %expect }, \%expect, 'URL matching' );

   # The format of the --allowed-upstreams option
   $repo->update_allowed_upstreams('https://a.example/, https://b.example/');
   is( $repo->allowed_upstreams, [ 'https://a.example/', 'https://b.example/' ], 'list replaces' );
   $repo->update_allowed_upstreams('+https://c.example/');
   is( $repo->allowed_upstreams, [ map "https://$_.example/", qw( a b c ) ], '+ appends' );
   $repo->update_allowed_upstreams('');
   is( $repo->allowed_upstreams, [], 'empty allows nothing' );
   like( dies { $repo->update_allowed_upstreams('+darkpan.example.com') }, qr/Invalid upstream URL 'darkpan\.example\.com'/,
      'URL without a scheme' );
   like( dies { $repo->update_allowed_upstreams('file:///tmp/') }, qr/Invalid upstream URL/, 'file URL' );
   is( $repo->allowed_upstreams, [], 'unchanged after an error' );
   CPAN::InGit->update_allowed_upstreams('+https://d.example/');
   is( $CPAN::InGit::allowed_upstreams[-1], 'https://d.example/', 'class method changes the global' );
   is( CPAN::InGit->new(repo => $repo->git_repo)->allowed_upstreams, \@CPAN::InGit::allowed_upstreams,
      'which new objects copy' );

   # Mirrors refuse to contact an upstream which isn't allowed
   $respond= sub { die "No network in tests\n" };
   my $mtree= CPAN::InGit::MutableTree->new(parent => $repo);
   $mtree->set_path('cpan_ingit.json', \'{"upstream_url":"https://upstream.invalid/cpan/","upstream_backup_url":"https://backup.invalid/cpan/","autofetch":1,"package_details_max_age":1e9}');
   $mtree->set_path('modules/02packages.details.txt', \$package_details_txt);
   $mtree->commit('Mirror of an unlisted upstream', create_branch => 'unlisted');
   my $mirror= $repo->get_archive_tree('unlisted');
   like( dies { $mirror->fetch_upstream_file('authors/id/A/AB/ABC/Foo-1.0.tar.gz', undef_if_404 => 1) },
      qr/upstream_url 'https:\/\/upstream\.invalid\/cpan\/' of tree 'unlisted' is not an allowed upstream.*--allowed-upstreams/,
      'fetch_upstream_file refuses' );
   like( dies { $mirror->get_path('authors/id/A/AB/ABC/Foo-1.0.tar.gz') }, qr/not an allowed upstream/, 'autofetch refuses' );
   like( dies { $mirror->get_dist('A/AB/ABC/Foo-1.0.tar.gz', fetch => 1) }, qr/not an allowed upstream/, 'get_dist refuses' );
   is( \@requested, [], 'no requests made' );

   # The backup upstream is only used if allowed
   $repo->allowed_upstreams([ 'https://upstream.invalid/cpan/' ]);
   $respond= sub ($url) { bless { url => $url }, 'MockTx' };
   local *MockTx::result= sub ($self) { $self };
   local *MockTx::code= sub ($self) { 404 };
   local *MockTx::message= sub ($self) { 'Not Found' };
   local *MockTx::is_success= sub ($self) { 0 };
   my @warnings;
   Log::Any::Adapter->set({ lexically => \my $guard }, 'Capture', text => \@warnings, log_level => 'warning');
   is( $mirror->fetch_upstream_file('authors/id/A/AB/ABC/Foo-1.0.tar.gz', undef_if_404 => 1), undef, 'not found' );
   is( \@requested, [ 'https://upstream.invalid/cpan/authors/id/A/AB/ABC/Foo-1.0.tar.gz' ], 'backup not tried' );
   like( join("\n", @warnings), qr/Not trying upstream_backup_url 'https:\/\/backup\.invalid\/cpan\/'/, 'with a warning' );
   $repo->update_allowed_upstreams('+https://backup.invalid/cpan/');
   @requested= ();
   $mirror->fetch_upstream_file('authors/id/A/AB/ABC/Foo-1.0.tar.gz', undef_if_404 => 1);
   is( \@requested, [ map "https://$_.invalid/cpan/authors/id/A/AB/ABC/Foo-1.0.tar.gz", qw( upstream backup ) ],
      'allowed backup is tried' );

   # The download limit counts what was downloaded, and refuses further downloads once reached
   local *MockTx::is_success= sub ($self) { $self->{url} !~ /missing/ };
   local *MockTx::code= sub ($self) { $self->{url} =~ /missing/? 404 : 200 };
   local *MockTx::body= sub ($self) { 'x' x 100 };
   $repo->downloaded_bytes(0);
   $repo->download_limit(150);
   @requested= ();
   is( $mirror->fetch_upstream_file('authors/id/A/AB/ABC/missing.tar.gz', undef_if_404 => 1), undef, 'not found' );
   ok( $mirror->fetch_upstream_file("authors/id/A/AB/ABC/$_", undef_if_404 => 1), "download $_" ) for qw( One-1.0.tar.gz Two-1.0.tar.gz );
   is( $repo->downloaded_bytes, 200, 'counted what was downloaded, past the limit by the last file' );
   my $err= dies { $mirror->fetch_upstream_file('authors/id/A/AB/ABC/Three-1.0.tar.gz', undef_if_404 => 1) };
   isa_ok( $err, 'CPAN::InGit::DownloadLimit' );
   is( "$err", "Not downloading authors/id/A/AB/ABC/Three-1.0.tar.gz: this process has reached its download limit of 150 bytes\n",
      'message' );
   is( [ map m{([^/]+)\z}, @requested ], [ qw( missing.tar.gz missing.tar.gz One-1.0.tar.gz Two-1.0.tar.gz ) ],
      'no request after reaching the limit' );
   $repo->download_limit(0);
   ok( $mirror->fetch_upstream_file('authors/id/A/AB/ABC/Three-1.0.tar.gz'), '0 means no limit' );

   # A fetched file is folded into the tree, so that its blob (and content) isn't held in memory
   my $blob= $mirror->add_upstream_author_file('A/AB/ABC/Four-1.0.tar.gz');
   Scalar::Util::weaken(my $weak= $blob);
   undef $blob;
   is( $weak, undef, 'the blob of a fetched file is released' );
   is( $mirror->_changes, {}, 'no pending changes' );
   is( $mirror->get_path('authors/id/A/AB/ABC/Four-1.0.tar.gz')->[0]->content, 'x' x 100, 'file is in the tree' );
   ok( $mirror->has_changes, 'and can be committed' );
};

subtest tar_mtime => sub {
   for my $time (1, 2147483648, 8589934591) {
      is( CPAN::InGit::ArchiveTree::_tar_mtime($time), $time, "preserve $time" );
   }
   for my $time (undef, -1, 0, 8589934592) {
      is( CPAN::InGit::ArchiveTree::_tar_mtime($time), 946684800,
         'use 2000-01-01 UTC for '.($time // 'missing timestamp') );
   }
};

done_testing;
