use strict;
use warnings;
use File::Temp ();
use Test::More;

# Every module must work when it is the only one loaded: no warnings, and
# the objects it creates inherit from Vips::Object (DESTROY -> g_object_unref).

my $isa = 'isa("Vips::Object") or die "not a Vips::Object\n"';
my %modules = (
    'Vips'            => '',
    'Vips::Const'     => '',
    'Vips::Error'     => '',
    'Vips::Image'     => "Vips::Image->new_from_array([1])->$isa",
    'Vips::Operation' => "Vips::Operation->introspect('avg')",
    'Vips::Source'    => "Vips::Source->new_from_memory('x')->$isa",
    'Vips::Target'    => "Vips::Target->new_to_memory->$isa",
);

plan tests => scalar keys %modules;

my @inc = map { "-I$_" } grep { !ref } @INC;
for my $module (sort keys %modules) {
    # the child inherits STDERR: point it at a file while it runs
    my $log = File::Temp->new;
    open my $saved, '>&', \*STDERR or die "dup STDERR: $!";
    open STDERR, '>&', $log or die "redirect STDERR: $!";
    my $status = system($^X, @inc, '-w', "-M$module", '-e', "$modules{$module}; 1");
    open STDERR, '>&', $saved or die "restore STDERR: $!";

    my $stderr = do { local (@ARGV, $/) = $log->filename; <> };
    ok($status == 0 && $stderr eq '', "use $module alone: no errors, no warnings")
        or diag("exit status $status\n$stderr");
}
