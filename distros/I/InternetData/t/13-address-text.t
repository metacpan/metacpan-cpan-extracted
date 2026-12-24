use strict;
use warnings;

use lib 't/lib';

use Test::More;
use InternetData;
use InternetDataTest;
use InternetDataTest::Origin;

# The address a caller passes is text, sent as its UTF-8. Through 2.4.2 a zone's
# character past U+00FF was escaped as its code point, so the API read other
# text, and a reference in lookup_batch's list was sent under the name Perl
# prints for it.

# An object that stands for an address by printing as one.
package Address {
    sub new { my ($class, $text) = @_; return bless \$text, $class }
    use overload '""' => sub { ${ $_[0] } }, fallback => 1;
}

my $origin = InternetDataTest::Origin->new(sub {
    my ($c) = @_;
    return $c->render(json => InternetDataTest::Origin::batch_body($c)) if $c->req->method eq 'POST';
    $c->render(json => InternetDataTest::lookup(ip => $c->req->url->path->parts->[-1]));
});

sub client {
    return InternetData->new(base_url => $origin->url, api_key => 'k', retries => 0);
}

subtest 'a character past U+00FF is sent as its UTF-8' => sub {
    $origin->reset;
    eval { client()->lookup("2606:4700:4700::1111%\x{384}") };
    is_deeply([$origin->paths], ['/2606:4700:4700::1111%25%CE%84'], 'the zone goes as the character it is');
};

subtest 'a reference is no address, and is refused unsent' => sub {
    for my $case ([hash => {}], [array => ['1.1.1.1']], [code => sub { }], [scalar => \'1.1.1.1']) {
        my ($name, $value) = @$case;
        $origin->reset;
        eval { client()->lookup($value) };
        like($@, qr/\Alookup: expected an IP address/, "lookup refuses a $name reference");
        eval { client()->lookup_batch(['1.1.1.1', $value]) };
        like($@, qr/\Alookup_batch: expected an IP address/, "lookup_batch refuses a $name reference");
        is($origin->count, 0, "a $name reference: nothing was sent");
    }
};

subtest 'an object that prints as an address is still looked up' => sub {
    $origin->reset;
    is(eval { client()->lookup(Address->new('9.9.9.9'))->ip }, '9.9.9.9', 'by lookup');
    my $answers = eval { client()->lookup_batch([Address->new('9.9.9.8')]) };
    is($answers && $answers->{'9.9.9.8'} && $answers->{'9.9.9.8'}->ip, '9.9.9.8', 'and in a batch');
    is($origin->count, 2, 'one request each');
};

done_testing();
