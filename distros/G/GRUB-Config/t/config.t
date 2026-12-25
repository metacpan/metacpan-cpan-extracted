use v5.38;
use Test2::V0;
use lib 'lib';
use GRUB::Config;

my $text = "record \$greeting\n";
my $ast = GRUB::Config->parse($text);
is($ast, GRUB::Config::Parser->parse($text), 'parse delegates to the parser');

my $program = GRUB::Config->compile($ast);
is($program, GRUB::Config::Compiler->compile($ast), 'compile delegates to the compiler');

my @seen;
my $options = {
    variables => { greeting => 'hello' },
    dispatch_command => sub ($env, $request, $context) {
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 7 };
    },
};
my $result = GRUB::Config->run($program, $options);
is(\@seen, [['record', ['hello']]], 'run passes options and program to the runtime');
is($result->{status}, 7, 'run returns the runtime result');

{
    no warnings 'redefine';
    my @calls;
    local *GRUB::Config::Runtime::new = sub ($class, %args) {
        push @calls, [$class, \%args];
        return bless {}, 'GRUB::Config::Runtime';
    };
    local *GRUB::Config::Runtime::run = sub ($self, $input) {
        push @calls, $input;
        return wantarray ? ('first', 'second') : 'scalar';
    };
    my @values = GRUB::Config->run($program, $options);
    is(\@values, ['first', 'second'], 'run preserves list context');
    is(\@calls, [['GRUB::Config::Runtime', $options], $program],
        'run constructs a runtime with the supplied options');
    is(scalar GRUB::Config->run($program, $options), 'scalar', 'run preserves scalar context');
}

done_testing;
