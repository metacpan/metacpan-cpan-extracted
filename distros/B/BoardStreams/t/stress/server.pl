#!/usr/bin/env perl
# The application under test: one family of channels whose state counts
# the updates and keeps the last few ids, so every update has a diff.
use v5.44;
use Mojolicious::Lite -signatures;
use Future::AsyncAwait future_class => 'Mojo::Promise';
use Mojo::Pg;

my $pg = Mojo::Pg->new($ENV{BOARDSTREAMS_PG});
$pg->search_path([$ENV{BOARDSTREAMS_SCHEMA}]);
my $hub = plugin BoardStreams => { pg => $pg, heartbeat_interval => 1 };

sub record ($u, $name, $payload) {
    my $state = $u->state;
    $state->{count}++;
    push $state->{tail}->@*, $payload->{id};
    shift $state->{tail}->@* while $state->{tail}->@* > 5;
    $u->emit($name => $payload);
}

$hub->channel('chaos:*',
    initial_state => { count => 0, tail => [] },
    join          => sub ($ctx) { 1 },
    actions  => { mark => async sub ($ctx, $payload) { await $ctx->update(sub ($u) { record($u, marked => $payload) }) } },
    requests => {
        put => async sub ($ctx, $payload) {
            my $count;
            await $ctx->update(sub ($u) { record($u, put => $payload); $count = $u->state->{count} });
            return { id => $payload->{id}, count => $count };
        },
    },
);
app->start;
