package Test2::Tools::FastCheck::API;

use v5.36;

# Ported from src/fast-check.ts: everything available from `fc`, as class methods

use Test2::Tools::FastCheck::Util qw(parse_options);

my %METHODS = (
    'Arbitrary::Array'          => [ qw(array sparse_array unique_array) ],
    'Arbitrary::BigInt'         => [ qw(big_int) ],
    'Arbitrary::Clone'          => [ qw(clone) ],
    'Arbitrary::Commands'       => [ qw(async_model_run commands model_run scheduled_model_run) ],
    'Arbitrary::Constant'       => [ qw(boolean constant constant_from context falsy map_to_constant) ],
    'Arbitrary::Date'           => [ qw(date) ],
    'Arbitrary::EntityGraph'    => [ qw(entity_graph) ],
    'Arbitrary::Float'          => [ qw(double float) ],
    'Arbitrary::Frequency'      => [ qw(oneof option) ],
    'Arbitrary::Function'       => [ qw(compare_boolean_func compare_func func gen iterator) ],
    'Arbitrary::Id'             => [ qw(ulid uuid) ],
    'Arbitrary::Integer'        => [ qw(integer max_safe_integer max_safe_nat nat) ],
    'Arbitrary::Lorem'          => [ qw(lorem) ],
    'Arbitrary::MixedCase'      => [ qw(mixed_case) ],
    'Arbitrary::Object'         => [ qw(anything dictionary json json_value object record) ],
    'Arbitrary::Recursive'      => [ qw(chain_until letrec memo) ],
    'Arbitrary::Scheduler'      => [ qw(scheduler scheduler_for) ],
    'Arbitrary::String'         => [ qw(base64_string string) ],
    'Arbitrary::StringMatching' => [ qw(string_matching) ],
    'Arbitrary::Subarray'       => [ qw(shuffled_subarray subarray) ],
    'Arbitrary::Tuple'          => [ qw(tuple) ],
    'Arbitrary::Web'            => [ qw(domain email_address ip_v4 ip_v4_extended ip_v6
        web_authority web_fragments web_path web_query_parameters web_segment web_url) ],
    'Arbitrary::Wrappers' => [ qw(limit_shrink no_bias no_shrink) ],
    'Awaitable'           => [ qw(register_awaitable) ],
    'Global'              => [
        qw(install_global_plugin read_configure_global reset_configure_global reset_global_plugins)
    ],
    'Plugin' => [ qw(
        after_each before_each ignore_equal_values interrupt_after_time_limit skip_equal_values
        timeout unbiased
    ) ],
    'Precondition' => [ qw(pre) ],
    'Property'     => [ qw(property) ],
    'Reporter'     => [ qw(default_reporter) ],
    'Runner'       => [ qw(assert check) ],
    'Sampler'      => [ qw(log_statistics sample statistics) ],
    'Size'         => [ qw(create_depth_identifier get_depth_context_for) ],
    'Stringify'    => [ qw(hash has_to_string_method set_to_string_method stringify) ],
    'Value'        => [ qw(clone_if_needed has_clone_method set_clone_method) ],
);

for my $module (sort keys %METHODS) {
    my $package = "Test2::Tools::FastCheck::$module";
    require (($package =~ s{::}{/}gr) . '.pm');

    for my $name (@{ $METHODS{$module} }) {
        my $function = $package->can($name) or die "$package does not define $name";
        no strict 'refs';
        # goto: the errors about the number of arguments show the line of the caller
        *$name = sub { shift; goto &$function };
    }
}

sub configure_global ($class, @args) {
    my @known = (
        Test2::Tools::FastCheck::Runner::PARAMETERS(),
        Test2::Tools::FastCheck::Runner::GLOBAL_ONLY_PARAMETERS()
    );

    Test2::Tools::FastCheck::Global::configure_global(
        parse_options('fc->configure_global', \@known, \@args)
    );

    return;
}

1;
