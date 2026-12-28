=pod

Changing the ops in memory has to give what changing the source would give. So each mutant is also
written to a file, and the test runs again with that.

=cut

use v5.38;
use Test2::V0;

use Cwd qw(getcwd);
use File::Temp ();
use POSIX qw(SIGVTALRM);
use Test2::Mutation;
use Test2::Mutation::Mutators qw(changed_lines);
use Time::HiRes qw(ITIMER_VIRTUAL setitimer);

chdir 't/every' or die $!;
unshift @INC, map { m{\A/} ? $_ : getcwd() . "/../../$_" } grep { !ref } @INC;

my $result = Test2::Mutation->new(tests => ['test.pl'])->run;
is $result->{broken}, [], 'the test can be used' or diag map { $_->{output} } $result->{broken}->@*;
my @mutants = $result->{mutants}->@*;

my @source = do { open my $in, '<', 'lib/Every.pm' or die $!; <$in> };

# The lines after "+" have to be all there is to a mutant
my sub changed ($mutant) {
    my $new = changed_lines($mutant, \@source);
    ok scalar(%$new), "$mutant->{line}:$mutant->{column} can be shown";
    return join '', map { $new->{$_} // $source[ $_ - 1 ] } 1 .. @source;
}

my %count;
for my $mutant (@mutants) {
    my $directory = File::Temp->newdir;
    open my $out, '>', "$directory/Every.pm" or die $!;
    print $out my $source = changed($mutant);
    close $out;
    my $pid = fork // die $!;
    if (!$pid) {
        open STDOUT, '>', '/dev/null';
        open STDERR, '>', "$directory/errors";
        setitimer(ITIMER_VIRTUAL, 1);    # stays for the next program, and does not depend on what else runs
        exec $^X, (map { "-I$_" } "$directory", @INC), 'test.pl';
    }
    waitpid $pid, 0;
    my $expected = $? == 0 ? 'survived' : ($? & 127) == SIGVTALRM ? 'timeout' : 'killed';
    my $errors   = do { open my $errors, '<', "$directory/errors" or die $!; local $/; <$errors> // '' };
    unlike $errors, qr/Compilation failed|Undefined subroutine|construct can be "0"/, 'it compiles';
    my $line   = (split /^/, $source)[ $mutant->{line} - 1 ];
    my $status = $mutant->{status} eq 'not reached' ? 'survived' : $mutant->{status};
    is $status, $expected, "$mutant->{line}:$mutant->{column} $mutant->{text} -> $mutant->{replacement}"
       or diag $line, $errors;
    $count{$expected}++;
}
ok $count{killed} > 50 && $count{survived} > 10, 'there are enough of both' or diag join ' ', %count;

done_testing;
