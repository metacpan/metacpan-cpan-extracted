#!/usr/bin/env perl
# A Mojolicious search endpoint that does not block the server while Typesense
# answers. Two searches run at the same time; if one fails the page still works.
#
#   perl examples/mojolicious-async.pl daemon
#   curl 'http://127.0.0.1:3000/search?q=laptop'

use Mojolicious::Lite -signatures;
use Mojo::Promise;
use Typesense::Client;

# One client per process: it keeps its connections open between requests.
helper typesense => sub {
    state $ts = Typesense::Client->new(
        url     => $ENV{TYPESENSE_URL} // 'http://localhost:8108',
        api_key => $ENV{TYPESENSE_API_KEY} // die("set TYPESENSE_API_KEY\n"),
    );
};

get '/search' => sub ($c) {
    my $q = $c->param('q') // '';

    ## A promise is always rejected with its own error, so each search decides
    ## here what it is worth: this one degrades to an empty list.
    my $find = sub ($collection) {
        $c->typesense->search_p($collection, { q => $q, query_by => 'name' })->then(
            sub ($r)   { return { found => $r->{found}, hits => [ map { $_->{document} } @{ $r->{hits} } ] } },
            sub ($err) { $c->log->warn("$err"); return { found => 0, hits => [], unavailable => \1 } },
        );
    };

    $c->render_later;
    Mojo::Promise->all($find->('products'), $find->('brands'))->then(sub ($products, $brands) {
        $c->render(json => { products => $products->[0], brands => $brands->[0] });
    })->catch(sub ($err) { $c->reply->exception($err) });
};

app->start;
