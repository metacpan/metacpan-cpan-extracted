use strict;
use warnings;
use Test::More;
use Scalar::Util qw(blessed refaddr);
use HTTP::API::Core;
use HTTP::API::Core::Error;

# A legitimate subclass can have a false-valued name.  The class-name
# checks must use definedness rather than boolean truthiness.
{
    no strict 'refs';
    @{'0::ISA'} = ('HTTP::API::Core::Error');
}

my $original = bless HTTP::API::Core::Error->new(
    category  => 'transport',
    message   => 'structured failure from class zero',
    retryable => 0,
), '0';

is blessed($original), '0', 'test error has a false-valued package name';
ok $original->isa('HTTP::API::Core::Error'), 'test error is a core Error subclass';

{
    my $api = HTTP::API::Core->new(
        base_url => 'https://api.example.test',
        retry => { attempts => 1 },
        transport => sub { die $original },
    );

    my $caught;
    eval { $api->get('/transport'); 1 } or $caught = $@;

    is refaddr($caught), refaddr($original),
        'transport preserves the same false-valued Error subclass instance';
    is ref($caught), '0', 'transport keeps the original subclass';
}

{
    my $api = HTTP::API::Core->new(
        base_url => 'https://api.example.test',
        retry => { attempts => 1 },
        hooks => { before_request => sub { die $original } },
        transport => sub { die 'transport must not run' },
    );

    my $caught;
    eval { $api->get('/hook'); 1 } or $caught = $@;

    is refaddr($caught), refaddr($original),
        'hook preserves the same false-valued Error subclass instance';
    is ref($caught), '0', 'hook keeps the original subclass';
}

for my $mode (qw(next_url cursor page offset)) {
    my $failure = bless HTTP::API::Core::Error->new(
        category => 'transport', retryable => 0,
        message => 'second page temporarily unavailable',
    ), '0';
    my @urls;
    my $client = HTTP::API::Core->new(
        base_url => 'https://api.example.test',
        retry => { attempts => 1 },
        transport => sub {
            push @urls, $_[1];
            die $failure if @urls == 2;
            return {
                status => 200, headers => {},
                content => @urls == 1
                    ? '{"items":[1],"next":"/second","next_cursor":"private-cursor","more":true,"total":2}'
                    : '{"items":[2],"more":false,"total":2}',
            };
        },
    );
    my $pager = $client->paginate('/first', mode => $mode,
        page_size => 1, has_more => 'more', total => 'total');
    is($pager->next, 1, "$mode delivers the first page");
    my $caught;
    eval { $pager->next; 1 } or $caught = $@;
    is(refaddr($caught), refaddr($failure), "$mode preserves the same subclass error");
    my %position = (mode => $mode, pages_fetched => 1, page_size => 1);
    $position{page} = 2 if $mode eq 'page';
    $position{offset} = 1 if $mode eq 'offset';
    is_deeply($caught->pagination_context, \%position,
        "$mode records the failed page position for class zero");
    my $copy = $caught->pagination_context;
    $copy->{pages_fetched} = 999;
    is_deeply($caught->pagination_context, \%position,
        "$mode returns a defensive position copy");
    like($caught->diagnostic, qr/pagination_pages_fetched=1/,
        "$mode includes position in diagnostics");
    unlike($caught->diagnostic, qr/private-cursor/,
        "$mode keeps continuation details out of diagnostics");
    is($pager->next, 2, "$mode can retry the failed page");
    is($urls[2], $urls[1], "$mode retries the same page URL");
    is($pager->next, undef, "$mode finishes after the successful retry");
    is(scalar @urls, 3, "$mode makes no extra requests");
}

done_testing;
