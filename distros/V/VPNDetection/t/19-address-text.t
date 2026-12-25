use strict;
use warnings;

use lib 't/lib';

use Test::More;
use VPNDetection;
use VPNDetectionTest::Origin;

# The address a caller passes is text, sent as its UTF-8. Through 4.1.2 a
# character past U+00FF was escaped as its code point, so "8.8.8.\x{384}" asked
# about 8.8.8.84, and a reference was sent under the name Perl prints for it.

# An object that stands for an address by printing as one.
package Address {
    sub new { my ($class, $text) = @_; return bless \$text, $class }
    use overload '""' => sub { ${ $_[0] } }, fallback => 1;
}

my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    my $json = $c->req->json;
    return $c->render(json => VPNDetectionTest::Origin::batch_body($c, 1)) if $json;
    $c->render(json => { ip => $c->req->url->path->parts->[-1], is_vpn => \1 });
});

sub client {
    return VPNDetection->new(base_url => $origin->url, api_key => 'k', retries => 0);
}

# Only a zone can carry such a character to the wire: elsewhere the text is no
# address and is refused unsent.
subtest 'a character outside ASCII is sent as its UTF-8' => sub {
    for my $case (["\x{384}", '%CE%84'], ["\x{2603}", '%E2%98%83'], ["caf\x{e9}", 'caf%C3%A9']) {
        my ($zone, $escaped) = @$case;
        my $path = "/2606:4700:4700::1111%25$escaped";
        $origin->reset;
        eval { client()->lookup("2606:4700:4700::1111%$zone") };
        is_deeply([$origin->paths], [$path], "asked as $path");
    }
};

subtest 'a reference is no address, and is refused unsent' => sub {
    for my $case ([hash => {}], [array => ['1.1.1.1']], [code => sub { }], [scalar => \'1.1.1.1']) {
        my ($name, $value) = @$case;
        $origin->reset;
        my $answer = eval { client()->lookup($value) };
        like($@, qr/\Alookup: expected an IP address/, "lookup refuses a $name reference");
        $answer = eval { client()->lookup_batch(['1.1.1.1', $value]) };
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
