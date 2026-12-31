use strict;
use warnings;

# What the POD's CAVEATS say about the pure-Perl version. Each is a limit that
# a user can live with, not a feature, so it is tested here and not in t/.

use Test::More tests => 3;

use FindBin ();

# The walk in Data::Dig, even where Data::Dig::XS is installed
BEGIN { $ENV{PERL_DATA_DIG_BACKEND} = 'PP' }    ## no critic (RequireLocalizedPunctuationVars) for this process

use Data::Dig qw(dig dig_m);

use lib "$FindBin::Bin/../t/lib";
use Local::Fixture::Record;

my @functions = (                               #
    { function_name => 'dig',   function => \&dig },
    { function_name => 'dig_m', function => \&dig_m },
);

my $order = Local::Fixture::Record->new;

subtest 'caller, in a method that a step calls, gives Data::Dig' => sub {
    plan tests => 1 + @functions;

    is( $order->calling_package, 'main', 'a direct call gives the package that called the method' );

    for my $function_entry (@functions) {
        my $function_name = $function_entry->{function_name};
        my $function      = $function_entry->{function};

        is( $function->( $order, 'calling_package' ), 'Data::Dig', "$function_name(...) gives Data::Dig" );
    }
};

subtest 'a $SIG{__DIE__} handler runs twice when a step dies' => sub {
    my @cases = (
        {   steps => ['fail_with_string'],
            why   => 'a die in a method',
        },
        {   steps => ['missing'],
            why   => 'a missing method',
        },
    );

    plan tests => @functions * @cases;

    for my $function_entry (@functions) {
        my $function_name = $function_entry->{function_name};
        my $function      = $function_entry->{function};

        for my $case (@cases) {
            my $steps = $case->{steps};
            my $why   = $case->{why};

            my $outcome = do {
                my $times_handled = 0;
                local $SIG{__DIE__} = sub { $times_handled++ };

                eval { $function->( $order, @$steps ); 1 } ? 'lived' : $times_handled;
            };

            is( $outcome, 2, "$function_name(...) runs it twice: $why" );
        }
    }
};

subtest 'when a method written in C dies, its message is prefixed' => sub {
    plan tests => scalar @functions;

    # UNIVERSAL::isa is written in C, and dies without its argument. The
    # message is taken from a direct call, as the running Perl words it
    my $direct_error = eval { $order->isa; 1 } ? 'lived' : $@;
    $direct_error =~ s/[ ]at[ ].+[ ]line[ ]\d+[.]?\n\z//x;

    for my $function_entry (@functions) {
        my $function_name = $function_entry->{function_name};
        my $function      = $function_entry->{function};

        my $error            = eval { $function->( $order, 'isa' ); 1 } ? 'lived' : $@;
        my $expected_message = "$function_name: step 1, 'isa': $direct_error";

        # Older Carp ends a croak without a period
        like(
            $error,
            qr{ \A \Q$expected_message\E [ ] at [ ] \Q${\__FILE__}\E [ ] line [ ] \d+ \.? \n \z }x,
            "$function_name(...) adds the function name and step"
        );
    }
};
