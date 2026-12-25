package AsyncSuite;

use v5.36;

# What has to work whatever the awaitables are. The tests of t/async call it with a class each.

use Exporter 'import';
use Test2::V0;
use JSON::PP ();
use Test2::Tools::FastCheck;
use Test2::Tools::FastCheck::Awaitable qw(wait_for);

our @EXPORT = qw(load_or_skip run_async_suite);

# With fewer runs than by default, some of the expected failures may not be found
delete $ENV{FAST_CHECK_NUM_RUNS};

# These modules are not required to install the distribution. The CI sets ASYNC_TESTS=required.
sub load_or_skip (@modules) {
    for my $module (@modules) {
        next if eval "require $module; 1";
        die $@ if ($ENV{ASYNC_TESTS} // '') eq 'required';
        skip_all("$module is not available");
    }

    return;
}

# Compiles a file using async subs returning instances of $class
sub _load ($file, $class, $later) {
    my $code = do {
        open my $fh, '<', $file or die "$file: $!";
        local $/;
        <$fh>;
    };

    my $package = "AsyncSuite::Loaded";
    no strict 'refs';
    no warnings 'once';
    ${"${package}::CLASS"}    = $class;
    *{"${package}::later"}    = $later;
    *{"${package}::wait_for"} = \&wait_for;

    my $loaded = eval <<~CODE;
        package $package;
        use Future::AsyncAwait future_class => '$class';
        #line 1 "$file"
        $code
        CODE
    die $@ unless $loaded;

    return $loaded;
}

# $later returns an awaitable resolved by the event loop, a bit later
sub run_async_suite ($class, $later) {
    my @warnings;

    local $SIG{__WARN__} = sub ($warning) {
        # Whenever a failure is received by await, even when the async sub handles it
        push @warnings, $warning unless $warning =~ /\APromise::XS::Promise: Unhandled rejection/;
    };

    subtest 'same as fast-check' => sub {
        my $expected = JSON::PP->new->decode(do {
            open my $fh, '<:raw', 't/parity/asynchronous.json' or die $!;
            local $/;
            <$fh>;
        });

        my $executions = _load('t/lib/asynchronous.pl', $class, $later);
        is [ sort keys %$executions ], [ sort keys %$expected ], 'no execution has been forgotten';

        for my $name (sort keys %$executions) {
            is $executions->{$name}->(), $expected->{$name}, $name;
        }
    };

    _load('t/lib/asynchronous_behaviors.pl', $class, $later)->();

    is \@warnings, [], 'no warnings';
    return;
}

1;
