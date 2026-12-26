use strict;
use warnings;
BEGIN {
    unless (eval { require Test2::V0; require Test2::Tools::FastCheck; 1 }) {
        require Test::More;
        Test::More::plan(skip_all => 'Test2::V0 and Test2::Tools::FastCheck are needed');
    }
}
use Test2::V0;
use Test2::Tools::FastCheck;
use Test::Mojo;
use Mojolicious;
use Mojo::JSON qw(from_json);

sub client {
    my ($page, $props, $version) = @_;
    my $app = Mojolicious->new;
    $app->plugin(Inertia => {
        version => $version,
        layout  => '<div data-page="<%= $data_page %>"></div>',
    });
    $app->routes->get('/page' => sub { shift->inertia($page, $props) });
    return Test::Mojo->new($app);
}

sub request {
    my ($t, $headers) = @_;
    my $tx = $t->ua->build_tx(GET => '/page' => $headers);
    $t->app->handler($tx);
    return $tx->res;
}

my $name = fc->string(unit => fc->constant_from(qw(A B 0)), min_length => 1, max_length => 6);
my $text = fc->string(unit => fc->constant_from('a', '<', '&', '"', 'é', '雪'), max_length => 12);

property 'HTML and JSON deliver the same page' => [$name, $text], sub {
    my ($page, $value) = @_;
    my $t = client($page, {text => $value}, 'v1');
    my $html = request($t, {});
    my $json = request($t, {'X-Inertia' => 'true'});
    is $json->json->{props}, {text => $value};
    is from_json($html->dom->at('div')->attr('data-page')), $json->json;
}, num_runs => 10;

my $keys = fc->array(fc->constant_from(qw(a b 0 unknown)), min_length => 1, max_length => 5);
property 'partial reloads select existing props on the same component' => [$name, $keys, $text], sub {
    my ($page, $wanted, $value) = @_;
    my $props = {a => $value, b => undef, '0' => 1};
    my %wanted = map { $_ => 1 } @$wanted;
    my $subset = {map { $_ => $props->{$_} } grep { $wanted{$_} } keys %$props};
    my $called = 0;
    my $t = client($page, {%$props, a => sub { $called = 1; return $value }}, 'v1');
    for my $source ($page, "Old/$page") {
        $called = 0;
        my $res = request($t, {
            'X-Inertia' => 'true',
            'X-Inertia-Partial-Component' => $source,
            'X-Inertia-Partial-Data' => join(',', @$wanted),
        });
        my $expected = $source eq $page ? $subset : $props;
        is $res->json->{props}, $expected;
        is $called, exists $expected->{a} ? 1 : 0, 'lazy prop evaluated only when needed';
    }
}, num_runs => 10;

property 'stale asset versions trigger a reload' => [$name], sub {
    my ($version) = @_;
    my $t = client('Home', {}, $version);
    my $res = request($t, {'X-Inertia' => 'true', 'X-Inertia-Version' => "old-$version"});
    is $res->code, 409;
    is $res->headers->header('X-Inertia-Location'), '/page';
}, num_runs => 10;

done_testing;
