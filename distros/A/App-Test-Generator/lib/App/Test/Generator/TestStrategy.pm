package App::Test::Generator::TestStrategy;

use strict;
use warnings;
use Readonly;

# --------------------------------------------------
# Accessor type strings from the schema
# --------------------------------------------------
Readonly my $ACCESSOR_GETTER   => 'getter';
Readonly my $ACCESSOR_SETTER   => 'setter';
Readonly my $ACCESSOR_GETSET   => 'getset';

# --------------------------------------------------
# Output type strings from the schema
# --------------------------------------------------
Readonly my $TYPE_BOOLEAN => 'boolean';
Readonly my $TYPE_OBJECT  => 'object';
Readonly my $TYPE_VOID    => 'void';

# --------------------------------------------------
# Default confidence threshold for plan generation
# --------------------------------------------------
Readonly my $DEFAULT_CONFIDENCE => 'medium';

# --------------------------------------------------
# Test plan flag keys written to the method plan
# --------------------------------------------------
Readonly my $TEST_CONTEXT         => 'context_tests';
Readonly my $TEST_PREDICATE       => 'predicate_test';
Readonly my $TEST_GETTER          => 'getter_test';
Readonly my $TEST_SETTER          => 'setter_test';
Readonly my $TEST_GETSET          => 'getset_test';
Readonly my $TEST_OBJECT_INJECT   => 'object_injection_test';
Readonly my $TEST_BOOLEAN_SET     => 'boolean_set_test';
Readonly my $TEST_VOID            => 'void_context_test';
Readonly my $TEST_ERROR_HANDLING  => 'error_handling_test';
Readonly my $TEST_BOUNDARY        => 'boundary_tests';
Readonly my $TEST_CHAINING        => 'chaining_test';
Readonly my $TEST_BASIC           => 'basic_test';

our $VERSION = '0.55';

=head1 VERSION

Version 0.55

=head1 DESCRIPTION

Generates a test strategy plan for all methods in a schema, determining
which test types should be produced for each method based on its
accessor classification, output type, and other metadata. Side-effect
and dependency-driven planning (mocking, isolation) is handled
separately by L<App::Test::Generator::Planner::Mock> and
L<App::Test::Generator::Planner::Isolation>.

This way a package's API can be automatically tested.

=head2 new

Construct a new TestStrategy.

    my $strategy = App::Test::Generator::TestStrategy->new(
        schema     => \%schemas,
        thresholds => { confidence => 'high' },
    );

=head3 Arguments

=over 4

=item * C<schema>

A hashref of method name to schema hashref
Optional - defaults to
an empty hashref.

=item * C<thresholds>

A hashref of threshold configuration.
Optional - defaults to
C<< { confidence => 'medium' } >>.

=back

=head3 Returns

A blessed hashref.

=head3 API specification

=head4 input

    {
        schema     => { type => 'hashref', optional => 1 },
        thresholds => { type => 'hashref', optional => 1 },
    }

=head4 output

    {
        type => OBJECT,
        isa  => 'App::Test::Generator::TestStrategy',
    }

=cut

sub new {
	my ($class, %args) = @_;
	return bless {
		schema     => $args{schema}     || {},
		thresholds => $args{thresholds} || { confidence => $DEFAULT_CONFIDENCE },
		plans      => {},
	}, $class;
}

=head2 generate_plan

Generate a test plan for all methods in the schema and return it as
a hashref mapping method names to plan hashrefs.

    my $strategy = App::Test::Generator::TestStrategy->new(
        schema => \%schemas,
    );
    my $plan = $strategy->generate_plan;

    for my $method (keys %{$plan}) {
        print "$method: ", join(', ', keys %{ $plan->{$method} }), "\n";
    }

=head3 Arguments

None beyond C<$self>.

=head3 Returns

A hashref mapping method names to test plan hashrefs, each containing
boolean flags for the test types that should be generated.  A flag is
present (with the value 1) only when it applies:

    flag                    set when the method's schema has
    context_tests           output._context_aware
    predicate_test          output.type 'boolean'
    getter_test             accessor.type 'getter'
    setter_test             accessor.type 'setter'
    getset_test             accessor.type 'getset'
    object_injection_test   accessor.type 'getset' and its first argument
                            has type 'object'
    boolean_set_test        accessor.type 'getset' and its first argument
                            has type 'boolean'
    void_context_test       output.type 'void'
    error_handling_test     output._error_return or
                            output.success_failure_pattern
    boundary_tests          a non-empty _yamltest_hints
    chaining_test           output._returns_self
    basic_test              none of the above

An C<output> that is not a hashref (such as the string C<undef>) is read as
no output metadata.  The plans are also kept in the object, so a second
call returns the same hashref.

=head3 API specification

=head4 input

    {
        self => { type => OBJECT, isa => 'App::Test::Generator::TestStrategy' },
    }

=head4 output

    {
        type => 'hashref',
        keys => {
            '*' => { type => 'hashref' },
        },
    }

=cut

sub generate_plan {
	my $self = $_[0];

	for my $method (keys %{ $self->{schema} }) {
		my $schema = $self->{schema}{$method};

		# Generate and store the plan for this method
		$self->{plans}{$method} = $self->_plan_for_method($schema);
	}

	return $self->{plans};
}

# --------------------------------------------------
# _plan_for_method
#
# Determine which test types should be
#     generated for a single method based on
#     its schema metadata.
#
# Entry:      $schema - the per-method schema hashref
#
# Exit:       Returns a hashref of test type flags.
#             Always contains at least basic_test => 1.
#
# Side effects: None.
#
# Notes:      All string comparisons use // '' guards
#             to avoid uninitialized value warnings
#             when schema fields are absent.
# --------------------------------------------------
sub _plan_for_method {
	my ($self, $schema) = @_;

	my %plan;

	# A schema spells "returns nothing" as the string 'undef'
	my $output = (ref($schema->{output}) eq 'HASH') ? $schema->{output} : {};

	# --------------------------------------------------
	# Context-aware returns need both scalar and list
	# context tests to verify correct behaviour in each
	# --------------------------------------------------
	if($output->{_context_aware}) {
		$plan{$TEST_CONTEXT} = 1;
	}

	# --------------------------------------------------
	# Accessor detection — choose test types based on
	# whether the method is a getter, setter, or both
	# --------------------------------------------------
	if($schema->{accessor} && scalar keys %{ $schema->{accessor} }) {
		my $acc_type = $schema->{accessor}{type} // '';

		if($acc_type eq $ACCESSOR_GETTER) {
			# Boolean getters are predicates and need
			# truthy/falsy tests in addition to getter tests
			if(($output->{type} // '') eq $TYPE_BOOLEAN) {
				$plan{$TEST_PREDICATE} = 1;
			}
			$plan{$TEST_GETTER} = 1;

		} elsif($acc_type eq $ACCESSOR_SETTER) {
			$plan{$TEST_SETTER} = 1;

		} elsif($acc_type eq $ACCESSOR_GETSET) {
			# For getset accessors, check the input parameter
			# type to determine if object injection or boolean
			# set tests are more appropriate. Sort by position (keys
			# %hash has no defined order) so the choice is deterministic
			# if more than one candidate is present.
			my $input = $schema->{input} || {};
			my ($param) = sort {
				($input->{$a}{position} // 9999) <=> ($input->{$b}{position} // 9999)
				|| $a cmp $b
			} grep { !/^_/ } keys %{ $input };
			my $param_type = ($param && $input->{$param}{type}) // '';

			if($param_type eq $TYPE_OBJECT) {
				$plan{$TEST_OBJECT_INJECT} = 1;
			} elsif($param_type eq $TYPE_BOOLEAN) {
				$plan{$TEST_BOOLEAN_SET} = 1;
			}
			$plan{$TEST_GETSET} = 1;
		}
	}

	# --------------------------------------------------
	# Void return type — verify the method returns nothing
	# and does not accidentally return a useful value
	# --------------------------------------------------
	if(($output->{type} // '') eq $TYPE_VOID) {
		$plan{$TEST_VOID} = 1;
	}

	# --------------------------------------------------
	# Error handling — verify error return conventions
	# are tested explicitly
	# --------------------------------------------------
	if($output->{_error_return}
	|| $output->{success_failure_pattern}) {
		$plan{$TEST_ERROR_HANDLING} = 1;
	}

	# --------------------------------------------------
	# Boundary hints from YAML test configuration —
	# generate boundary/equivalence class tests
	# --------------------------------------------------
	if($schema->{_yamltest_hints} && keys %{ $schema->{_yamltest_hints} }) {
		$plan{$TEST_BOUNDARY} = 1;
	}

	# --------------------------------------------------
	# Method chaining — verify that $self is returned
	# and that calls can be chained
	# --------------------------------------------------
	if($output->{_returns_self}) {
		$plan{$TEST_CHAINING} = 1;
	}

	# --------------------------------------------------
	# Boolean output — needs predicate tests regardless
	# of whether an accessor was detected
	# --------------------------------------------------
	if(($output->{type} // '') eq $TYPE_BOOLEAN) {
		$plan{$TEST_PREDICATE} = 1;
	}

	# --------------------------------------------------
	# Always generate at least a basic call test even
	# if no other test types were identified
	# --------------------------------------------------
	$plan{$TEST_BASIC} = 1 unless %plan;

	return \%plan;
}

=head1 SUPPORT

This module is provided as-is without any warranty.

=head1 LICENCE AND COPYRIGHT

Copyright 2025-2026 Nigel Horne.

Usage is subject to the terms of GPL2.
If you use it,
please let me know.

=cut

1;
