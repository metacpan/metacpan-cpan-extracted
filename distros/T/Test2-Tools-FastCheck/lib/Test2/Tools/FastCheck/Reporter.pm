package Test2::Tools::FastCheck::Reporter;

use v5.36;

# Ported from src/check/plugin/DefaultReporterPlugin.ts and
# src/check/runner/utils/RunDetailsFormatter.ts

use Exporter 'import';
use Test2::Tools::FastCheck::Stringify qw(stringify);
use Test2::Tools::FastCheck::Util qw(parse_options);

our @EXPORT_OK = qw(default_reporter default_report_message build_error_message);

my %STATUS_ICON = (success => 'v', failure => 'x', skipped => '!');

sub _format_execution_summary (@trees) {
    my @lines = ('Execution summary:');
    my @stack = map { [ 1, $_ ] } reverse @trees;

    while (my $entry = pop @stack) {
        my ($depth, $tree) = @$entry;
        push @lines,
             '. ' x ($depth - 1) . "$STATUS_ICON{ $tree->{status} } " . stringify($tree->{value});
        push @stack, map { [ $depth + 1, $_ ] } reverse @{ $tree->{children} };
    }

    return join "\n", @lines;
}

sub _format_failures (@failures) {
    return 'No failure encountered' unless @failures;
    return join "\n- ", 'Encountered failures were:', map { stringify($_) } @failures;
}

sub _format_hints (@hints) {
    return "Hint: $hints[0]" if @hints == 1;
    return join "\n", map { 'Hint (' . ($_ + 1) . "): $hints[$_]" } 0 .. $#hints;
}

sub build_error_message ($details, $message, @hints) {
    my $verbose = $details->{verbose};
    push @hints, 'Increase the verbosity level to see more details about the run' if $verbose < 2;

    return join "\n\n", $message,
         (
             $verbose >= 2 ? _format_execution_summary(@{ $details->{execution_summary} })
                 : $verbose == 1 ? _format_failures(@{ $details->{failures} })
                 : ()
         ),
         (@hints ? _format_hints(@hints) : ());
}

sub _format_error ($error) {
    my $string;
    local $@;

    eval {
        $string = "$error";
        1;
    } or $string = 'Failed to serialize the error';

    $string =~ s/\s+\z//;
    return "\nGot error:" . ($string =~ /\n/ ? "\n" : ' ') . $string;
}

sub default_report_message ($details, %options) {
    return undef unless $details->{failed};

    my $error = $options{no_error_in_report}
        || !defined $details->{error_instance} ? '' : _format_error($details->{error_instance});

    if (defined $details->{counterexample_path}) {
        return build_error_message($details,
            <<~MESSAGE . "Shrunk $details->{num_shrinks} time(s)$error");
            Property failed after $details->{num_runs} tests
            { seed => $details->{seed}, path => "$details->{counterexample_path}", end_on_failure => 1 }
            Counterexample: @{[ stringify($details->{counterexample}) ]}
            MESSAGE
    }
    return build_error_message(
        $details,
        "Property could not start because plugin setup failed$error"
    ) unless $details->{interrupted};

    return build_error_message(
        $details,
        <<~MESSAGE . "Skipped $details->{num_skips} time(s)",
            Failed to run property, too many pre-condition failures encountered
            { seed => $details->{seed} }

            Ran $details->{num_runs} time(s)
            MESSAGE
        'Try to reduce the number of rejected values by combining map, chain and built-in arbitraries',
        'Increase failure tolerance by setting max_skips_per_run to an higher value',
    );
}

sub default_reporter (@args) {
    my $options = parse_options('fc->default_reporter', ['no_error_in_report'], \@args);

    return sub ($index, $store) {
        return {
            on_all_runs_complete => sub ($details) {
                my $message = default_report_message($details, %$options) // return;
                die Test2::Tools::FastCheck::Failure->new($message, $details);
            },
        };
    };
}

# Exception thrown by fc->assert
package Test2::Tools::FastCheck::Failure;

use overload '""' => sub ($self, @) { "$self->{message}\n" }, 'bool' => sub { 1 }, fallback => 1;

sub new ($class, $message, $details) {
    bless { message => $message, run_details => $details }, $class;
}

sub message ($self) { $self->{message} }

sub run_details ($self) { $self->{run_details} }

sub cause ($self) { $self->{run_details}{error_instance} }

1;
