use strict;
use warnings;
use Test::More;
use Scalar::Util qw(blessed);

use WebService::IGamingTools;

plan skip_all => 'Set IGT_API_KEY to run the live tests' unless $ENV{IGT_API_KEY};

# One call per method against the live API. The key is never printed.
my $igt = WebService::IGamingTools->new( api_key => $ENV{IGT_API_KEY} );

my $slots = $igt->search_slots( search => 'bass', page_size => 2 );
ok( @{ $slots->{results} }, 'search_slots: results' );
if ( defined $slots->{next_cursor} ) {
    my $more = $igt->search_slots( search => 'bass', page_size => 2, cursor => $slots->{next_cursor} );
    isnt( $more->{results}[0]{slug}, $slots->{results}[0]{slug}, 'search_slots: page 2 differs' ) if @{ $more->{results} };
}

my $slug = $slots->{results}[0]{slug};
my $slot = $igt->get_slot($slug);
is( $slot->{slug}, $slug, 'get_slot: data unwrapped' );

my $providers = $igt->list_providers( page_size => 2 );
ok( @{ $providers->{results} }, 'list_providers: results' );
my $p = $igt->get_provider( $providers->{results}[0]{slug} );
is( $p->{slug}, $providers->{results}[0]{slug}, 'get_provider: slug' );

ok( @{ $igt->list_regulators( page_size => 2 )->{results} }, 'list_regulators: results' );
ok( @{ $igt->list_news( language => 'en', page_size => 2 )->{results} }, 'list_news: results' );

my $err = eval { $igt->get_slot('no-such-slot-igt-perl-client-test'); 1 } ? undef : $@;
ok( blessed $err && $err->isa('WebService::IGamingTools::Error'), 'unknown slug: Error object' );
is( $err->status, 404, 'unknown slug: 404' );
note( 'unknown slug: code=' . ( defined $err->code ? $err->code : 'undef' ) . ' detail=' . ( defined $err->detail ? $err->detail : 'undef' ) );

$err = eval { $igt->search_slots( rtp_min => 'abc' ); 1 } ? undef : $@;
if ( blessed $err ) {
    note( 'bad rtp_min: HTTP ' . $err->status . ' code=' . ( defined $err->code ? $err->code : 'undef' )
          . ' fields=' . join( ',', sort keys %{ $err->field_errors } ) );
    is( $err->status, 400, 'bad filter value: 400' );
}
else {
    pass('bad filter value accepted by the API');
}

done_testing;
