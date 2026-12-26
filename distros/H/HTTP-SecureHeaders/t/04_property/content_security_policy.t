use Test2::V0;
use Test2::Require::Module 'Test2::Tools::FastCheck';

use Test2::Tools::FastCheck;
use HTTP::SecureHeaders;

# refs https://w3c.github.io/webappsec-csp/#framework-directive-source-list
my $source = fc->oneof(
    fc->constant_from(qw(* 'self' 'none' 'unsafe-inline' 'strict-dynamic' https: data:)),
    fc->domain,
    fc->domain->map(sub { "https://*.$_[0]:443" }),
    fc->base64_string(min_length => 4)->map(sub { "'nonce-$_[0]'" }),
);

my $name = fc->constant_from(
    qw(default-src script-src style-src img-src connect-src fenced-frame-src frame-ancestors form-action)
);

my $source_list = fc->tuple($name, fc->array($source, min_length => 1, max_length => 4))
    ->map(sub { my ($name, $sources) = @{$_[0]}; join ' ', $name, @$sources });

my $directive = fc->oneof(
    { arbitrary => $source_list, weight => 3 },
    fc->subarray([qw(allow-forms allow-scripts allow-popups)])->map(sub { join ' ', 'sandbox', @{$_[0]} }),
    fc->subarray([qw(foo bar 'allow-duplicates')])->map(sub { join ' ', 'trusted-types', @{$_[0]} }),
    fc->constant_from(
        "webrtc 'allow'", "webrtc 'block'", "require-trusted-types-for 'script'",
        'upgrade-insecure-requests', 'block-all-mixed-content',
    ),
);

# refs https://w3c.github.io/webappsec-csp/#csp-header
my $separator = fc->constant_from('; ', ';', ' ; ', "\t;", ';;', '; ; ');

my $policy = fc->tuple(
    $directive,
    fc->array(fc->tuple($separator, $directive), max_length => 3),
    fc->option($separator, nil => ''),
)->map(sub { my ($first, $others, $end) = @{$_[0]}; join '', $first, (map { @$_ } @$others), $end });

my $invalid_character = fc->string(unit => 'binary', min_length => 1, max_length => 1)
    ->filter(sub { $_[0] =~ /[^\t\x20-\x2B\x2D-\x7E]/ });

sub is_accepted { HTTP::SecureHeaders::check_content_security_policy($_[0]) }

property 'accepts valid policies' => [ $policy ], sub {
    my ($policy) = @_;
    ok is_accepted($policy);
};

property 'refuses invalid characters, wherever they are' => [ $policy, $invalid_character, fc->nat ], sub {
    my ($policy, $character, $offset) = @_;
    substr($policy, $offset % (1 + length $policy), 0) = $character;
    ok !is_accepted($policy);
};

property 'refuses invalid names' => [ $directive, fc->constant_from(split //, q{!"#$%&'()*+./:<=>?@[]^_`{|}~}) ], sub {
    my ($directive, $character) = @_;
    ok !is_accepted("$character$directive");
};

property 'refuses a policy without any directive' => [ fc->string(unit => fc->constant_from(' ', "\t", ';')) ], sub {
    my ($policy) = @_;
    ok !is_accepted($policy);
};

done_testing;
