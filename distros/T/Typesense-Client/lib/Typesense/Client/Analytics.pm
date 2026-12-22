package Typesense::Client::Analytics;
$Typesense::Client::Analytics::VERSION = '0.002';
use v5.38;
use warnings;
use Object::Pad;

use constant RULE_NOT_FOUND => 'Rule not found';

class Typesense::Client::Analytics :strict(params) {
    field $client :param;

    ## ---- rules -----------------------------------------------------------

    ## v30 lists rules as an ARRAY and filters by rule_tag; v29 and earlier
    ## return { rules => [...] }. The shape is passed through, not hidden.
    method rules (%params) {
        $client->request(GET => '/analytics/rules' . _query($client, \%params));
    }

    method rule ($name) { $client->request(GET => $client->_path(analytics => rules => $name)) }

    method upsert_rule ($name, $body) {
        $client->request(PUT => $client->_path(analytics => rules => $name), json => $body);
    }

    ## v30 answers a missing rule with 400 "Rule not found", not 404.
    method delete_rule ($name) {
        $client->request(DELETE => $client->_path(analytics => rules => $name),
                         ok_404 => 1, not_found_400 => RULE_NOT_FOUND);
    }

    ## v30: POST /analytics/rules with one rule (a hash) or several (an array).
    ## With several, the answer is a list in which a rule that was refused
    ## carries {error} - check each element, a 200 does not mean all of them.
    method create_rules ($rules) {
        $client->request(POST => '/analytics/rules', json => $rules);
    }

    ## ---- events ----------------------------------------------------------

    ## $data carries doc_id and, optionally, user_id (the same identifier sent
    ## with the search as x-typesense-user-id: without it Typesense aggregates
    ## by IP, and behind a proxy that is one single person). The search side of
    ## that pairing is Typesense::Client::search with headers => {...}.
    method event ($type, $name, $data) {
        $client->request(POST => '/analytics/events',
                         json => { type => $type, name => $name, data => $data });
    }

    method click      ($name, $data) { $self->event(click      => $name, $data) }
    method conversion ($name, $data) { $self->event(conversion => $name, $data) }
    method visit      ($name, $data) { $self->event(visit      => $name, $data) }

    ## v30: the event body as the v30 docs write it,
    ## { name => $rule, event_type => 'click', data => {...} }, unchanged.
    method send_event ($body) {
        $client->request(POST => '/analytics/events', json => $body);
    }

    ## v28+: the events a `log` rule recorded for one user. Typesense requires
    ## all three; n is at most 1000.
    method list_events ($user_id, $name, $n = 100) {
        $client->request(GET => '/analytics/events'
                              . _query($client, { user_id => $user_id, name => $name, n => $n }));
    }

    ## v30: write the in-memory aggregates out now, and count what is pending.
    method flush  { $client->request(POST => '/analytics/flush') }
    method status { $client->request(GET  => '/analytics/status') }

    ## ---- sugar -----------------------------------------------------------

    ## Aggregated queries land in an ordinary collection, so they are read by
    ## searching it: q=* sorted by descending counter.
    method top_queries ($destination, %opt) {
        $client->search($destination, {
            q        => '*',
            query_by => 'q',
            sort_by  => 'count:desc',
            per_page => $opt{limit} // 50,
            ($opt{page} ? (page => $opt{page}) : ()),
        });
    }

    ## Non-blocking counterparts.
    method rules_p (%params) {
        $client->request_p(GET => '/analytics/rules' . _query($client, \%params));
    }

    method rule_p ($name) { $client->request_p(GET => $client->_path(analytics => rules => $name)) }

    method upsert_rule_p ($name, $body) {
        $client->request_p(PUT => $client->_path(analytics => rules => $name), json => $body);
    }

    method delete_rule_p ($name) {
        $client->request_p(DELETE => $client->_path(analytics => rules => $name),
                           ok_404 => 1, not_found_400 => RULE_NOT_FOUND);
    }

    method create_rules_p ($rules) {
        $client->request_p(POST => '/analytics/rules', json => $rules);
    }

    method send_event_p ($body) {
        $client->request_p(POST => '/analytics/events', json => $body);
    }

    method list_events_p ($user_id, $name, $n = 100) {
        $client->request_p(GET => '/analytics/events'
                                . _query($client, { user_id => $user_id, name => $name, n => $n }));
    }

    method flush_p  { $client->request_p(POST => '/analytics/flush') }
    method status_p { $client->request_p(GET  => '/analytics/status') }

    method event_p ($type, $name, $data) {
        $client->request_p(POST => '/analytics/events',
                         json => { type => $type, name => $name, data => $data });
    }

    method click_p      ($name, $data) { $self->event_p(click      => $name, $data) }

    method conversion_p ($name, $data) { $self->event_p(conversion => $name, $data) }

    method visit_p      ($name, $data) { $self->event_p(visit      => $name, $data) }

    method top_queries_p ($destination, %opt) {
        $client->search_p($destination, {
            q        => '*',
            query_by => 'q',
            sort_by  => 'count:desc',
            per_page => $opt{limit} // 50,
            ($opt{page} ? (page => $opt{page}) : ()),
        });
    }

    ## '?k=v...' or nothing at all: an empty '?' is a different URL for a cache.
    sub _query ($client, $params) {
        my $qs = $client->_qs($params);
        return length $qs ? "?$qs" : '';
    }
}

1;

__END__

=head1 NAME

Typesense::Client::Analytics - popular queries, no-hits queries and click events

=head1 SYNOPSIS

    my $a = $ts->analytics;

    # Aggregate what people search for into its own collection.
    $a->upsert_rule('popular_products', {
        type   => 'popular_queries',
        params => {
            source      => { collections => ['products'] },
            destination => { collection  => 'product_queries' },
            limit       => 1000,
            expand_query => \1,           # store the full term, not the prefix
        },
    });

    # And what they search for and do not find.
    $a->upsert_rule('nohits_products', {
        type   => 'nohits_queries',
        params => {
            source      => { collections => ['products'] },
            destination => { collection  => 'product_nohits' },
            limit       => 1000,
        },
    });

    # Feed real popularity back into ranking.
    $a->upsert_rule('product_popularity', {
        type   => 'counter',
        params => {
            source => { collections => ['products'],
                        events => [ { type => 'click', weight => 1,
                                      name => 'product_click' } ] },
            destination => { collection => 'products', counter_field => 'popularity' },
        },
    });

    ## The other half of the pairing: the same id on the search itself.
    $ts->search('products', { q => 'laptop', query_by => 'name' },
                headers => { 'x-typesense-user-id' => $session_id });

    $a->click('product_click', { doc_id => '1024', user_id => $session_id });

    my $top = $a->top_queries('product_queries', limit => 20);

=head1 DESCRIPTION

Typesense can aggregate search traffic on its own. That matters most for a
type-ahead, where logging every keystroke server-side is both expensive and
useless: Typesense only counts a query after a B<four-second pause>, so what
lands in the destination collection is what the person actually finished
typing, not the prefixes on the way there.

=head2 The server has to be started for it

None of this works unless the server runs with:

    --enable-search-analytics=true
    --analytics-dir=/data/analytics
    --analytics-flush-interval=300      # seconds; the default is 3600

Without those flags rules can be created and will simply never produce
anything, which is a confusing way to fail. Check C<< $ts->debug >> or the
server log if a destination collection stays empty. On Typesense 27.1 it is
worse: the first analytics call made the server drop the connection and exit.

=head2 Two formats: v29 and earlier, and v30

v30 changed the rule format. A v29 rule

    { type => 'popular_queries',
      params => { source => { collections => ['products'] },
                  destination => { collection => 'top_queries' }, limit => 1000 } }

is refused by v30 (400 "Event type is required ..."), which wants

    { name => 'popular', type => 'popular_queries', collection => 'products',
      event_type => 'search',
      params => { destination_collection => 'top_queries', limit => 1000 } }

and a C<counter> rule with several events becomes one rule per event type.
Upgrading migrates existing rules, provided a snapshot was taken first (see
L<Typesense::Client/UPGRADING TO TYPESENSE V30>). This module passes bodies
through as they are: it does not translate one format into the other.

=head2 Rate limit

The server limits how many events it takes per client; past it, an event is
refused with B<HTTP 500 "event rate limit reached">. Behind a proxy every
visitor is the same client, so treat event delivery as best effort and never
let a failed event break the page that sent it.

=head2 Reading the results

There is no endpoint that returns aggregated analytics. The rules write into
ordinary collections, which you search like any other - that is all
L</top_queries> does.

=head2 Attributing events to people

Pass the same identifier as C<user_id> on events and as the
C<x-typesense-user-id> header (or C<X-TYPESENSE-USER-ID> parameter) on
searches. Without it Typesense falls back to the client IP, and behind a
reverse proxy that makes every visitor look like one very busy person.

=head1 METHODS

=head2 rules

    my $r = $a->rules;
    my $r = $a->rules(rule_tag => 'shop');    # v30

C<GET /analytics/rules>. v29 and earlier answer C<< { rules => [...] } >>; v30
answers an array, and filters by C<rule_tag>.

=head2 rule

C<GET /analytics/rules/{name}>.

=head2 upsert_rule

C<PUT /analytics/rules/{name}>. C<type> is C<popular_queries>,
C<nohits_queries> or C<counter> (and C<log> on v30). The body must be in the
format of the server's version. On v30 C<type>, C<collection> and
C<event_type> of an existing rule cannot change.

=head2 create_rules

    $a->create_rules(\%rule);
    $a->create_rules([ \%rule1, \%rule2 ]);

v30: C<POST /analytics/rules> with one rule or several. With several, the
answer is a list in which each refused rule carries an C<error>: check every
element, the HTTP 200 covers the whole request, not each rule.

=head2 delete_rule

C<DELETE /analytics/rules/{name}>. A rule that does not exist returns
C<< { not_found => 1 } >> on every version (v30 answers it with a 400).

=head2 event

    $a->event($type, $name, \%data);

C<POST /analytics/events>. C<$name> must match the event name declared in a
C<counter> rule for it to be counted.

=head2 click, conversion, visit

Shorthands for the three event types. v30 still accepts this body.

=head2 send_event

    $a->send_event({ name => 'clicks', event_type => 'click',
                     data => { doc_id => '42', user_id => $session } });

v30: C<POST /analytics/events> with the body as the v30 documentation writes it,
passed through unchanged.

=head2 list_events

    my $r = $a->list_events($user_id, $rule_name, $n);    # $n defaults to 100

v28+: C<GET /analytics/events>, the events a C<log> rule recorded for one user.
Typesense requires all three; C<$n> is at most 1000.

=head2 flush, status

v30: C<POST /analytics/flush> writes the in-memory aggregates out now;
C<GET /analytics/status> counts what is pending.

=head2 top_queries

    my $r = $a->top_queries($destination_collection, limit => 20);

Searches a C<popular_queries> or C<nohits_queries> destination collection,
ordered by count. Convenience only - it is a plain search.

=head1 SEE ALSO

L<Typesense::Client>

L<https://typesense.org/docs/latest/api/analytics-query-suggestions.html>

=head1 AUTHOR

SeHarrys

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by SeHarrys.

This is free software; you can redistribute it and/or modify it under the terms
of the Artistic License 2.0.

=cut
