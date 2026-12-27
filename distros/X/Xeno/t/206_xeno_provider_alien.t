use v5.40;
use experimental qw[builtin];
use Test2::V0;
use Config     qw[%Config];
use File::Path qw[make_path];
use File::Spec;
use File::Temp qw[tempdir];
use blib;
use Xeno::ABI;
use Xeno::Provider::Alien;
use Xeno::Store;
use Xeno::Util;
#
my $tmp       = tempdir( CLEANUP => 1 );
my $store     = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
my $abi       = Xeno::ABI->host_abi;
my $fake_http = bless {}, 'Local::FakeHTTP::Alien';
{
    no strict 'refs';
    *{'Local::FakeHTTP::Alien::get'} = sub ( $self, $url, $opts = {} ) {
        return {
            success => 1,
            content => '{"hits":{"hits":[{"_source":{"distribution":"Alien-MockLib","version":"1.4.2","abstract":"Mock Alien"}}]}}'
        };
    };
}
my @ran;
my $alien = Xeno::Provider::Alien->new(
    store       => $store,
    bin_path    => '/usr/bin/cpanm',
    http_client => $fake_http,
    cmd_runner  => sub ( $op, $cmd ) {
        push @ran, $cmd;

        # Fake cpanm installing Alien::MockLib into -L <stage>
        for my $i ( 0 .. $#$cmd ) {
            if ( $cmd->[$i] eq '-L' ) {
                my $stage = $cmd->[ $i + 1 ];
                my $p5    = File::Spec->catdir( $stage, 'lib', 'perl5', 'Alien' );
                my $inc   = File::Spec->catdir( $stage, 'include' );
                make_path( $p5, $inc );
                Xeno::Util::write_text(
                    File::Spec->catfile( $p5, 'MockLib.pm' ),
                    qq{package Alien::MockLib;\nsub version { '1.4.2' }\nsub install_type { 'share' }\nsub dist_dir { '$stage' }\nsub cflags { '-I$inc -DMOCK_ALIEN=1' }\nsub libs { '-L$stage/lib -lmocklib' }\n1;\n}
                );
            }
        }
        return 1;
    }
);
my $info = $alien->info( 'MockLib@^1.4', abi => $abi );
ok defined $info, 'Alien info resolved MockLib from MetaCPAN';
is $info->version, '1.4.2', 'Alien info picked version 1.4.2';
my $receipt = $alien->install( 'MockLib@^1.4', abi => $abi );
is $receipt->provider, 'alien',   'install returned alien receipt';
is $receipt->source,   'sandbox', 'install promoted into sandbox store';
is $receipt->version,  '1.4.2',   'receipt version';
like $receipt->cflags_string, qr[MOCK_ALIEN=1], 'extracted cflags from staged Alien::MockLib';
like $receipt->libs_string,   qr[mocklib],      'extracted libs from staged Alien::MockLib';
ok defined $receipt->env->{PERL5LIB} && ref( $receipt->env->{PERL5LIB} ) eq 'ARRAY', 'PERL5LIB populated on receipt';
like $receipt->env->{PERL5LIB}[0], qr[lib[\\\/]perl5\z],                       'PERL5LIB points to promoted store slot';
like join( ' ', @{ $ran[0] } ),    qr[--notest -L .* Alien::MockLib\@1\.4\.2], 'cpanm invoked with -L stage and pinned version';
#
done_testing();
