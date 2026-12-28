package Project;
use v5.38;
use Cwd ();
use Exporter 'import';
use File::Basename ();
use File::Path ();
use File::Temp ();
use Test2::Mutation;

our @EXPORT_OK = qw(mutate statuses);

my $home = Cwd::getcwd();
my @inc  = map { m{\A/} ? $_ : "$home/$_" } grep { !ref } @INC;

# mutate('lib/X.pm' => $source, 't/x.t' => $test, ...): runs all of it in a directory of its own.
# The options of Test2::Mutation may follow.
sub mutate (@files) {
    my %options   = ref $files[-1] ? (pop @files)->%* : ();
    my %files     = @files;
    my $directory = File::Temp->newdir;
    for my $path (keys %files) {
        File::Path::make_path("$directory/" . File::Basename::dirname($path));
        open my $out, '>', "$directory/$path" or die "$path: $!";
        print $out $files{$path};
        close $out or die "$path: $!";
    }
    local @INC = @inc;
    chdir $directory or die $!;
    my $result = eval { Test2::Mutation->new(timeout => 0.5, %options)->run };
    my $error  = $@;
    chdir $home or die $!;
    die $error if !$result;
    return $result;
}

# "1:20 && -> || killed"
sub statuses ($result) {
    die map { "$_->{test}: $_->{reason}\n$_->{output}" } $result->{broken}->@* if $result->{broken}->@*;
    return [ map { "$_->{line}:$_->{column} $_->{text} -> $_->{replacement} $_->{status}" } $result->{mutants}->@* ];
}

1;
