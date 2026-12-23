package App::Test::Generator::Exporter::YAML;

use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use Params::Validate::Strict 0.30;
use YAML::XS;

our $VERSION = '0.57';

=encoding utf8

=head1 NAME

App::Test::Generator::Exporter::YAML - Serialise a test plan to YAML

=head1 VERSION

Version 0.57

=cut

=head2 export

Serialise a plan hashref to a YAML file on disk.

=head3 Arguments

=over 4

=item * C<$plan>

A hashref representing the test plan to serialise.

=item * C<$file>

A string. The path to the output YAML file.

=back

=head3 Returns

Nothing.

=head3 Side effects

Creates or replaces C<$file>.  The directory must already exist.  The
name is used exactly as given: leading spaces and a leading C<< > >> or
C<<< >> >>> are part of the file name, not an output mode.

=head3 Usage example

    my $planner = App::Test::Generator::Planner->new(
        schemas => \%schemas,
        package => 'My::Module',
    );
    App::Test::Generator::Exporter::YAML->export($planner->build_plan(), 'plan.yml');

=head3 MESSAGES

=over 4

=item C<Can't open 'FILE' for output:> followed by the reason

C<$file> could not be created (from L<YAML::XS>).  C<FILE> starts with
C<./> when C<$file> starts with a space or C<< > >>.

=item C<Cannot write FILE: REASON>

C<$file> was opened but the YAML could not be written in full (for example
a full disk).

=item C<... Parameter 'plan' ...>, C<... Parameter 'file' ...>

An argument is missing or of the wrong type (from
L<Params::Validate::Strict>).

=back

=head3 API specification

=head4 input

    {
        self => { type => 'object' },
        plan => { type => 'hashref' },
        file => { type => 'string', min => 1 },
    }

=head4 output

    { type => UNDEF }

=head4 domains

Tested by F<t/domain.t>.

=over 4

=item * C<plan>: any hashref, including C<{}>.  C<undef> croaks with
C<Required parameter 'plan' is missing>; an arrayref, a string or any other
reference with C<Parameter 'plan' must be an hashref>.

=item * C<file>: at least 1 character.  C<''> croaks with
C<Parameter 'file' too short>, C<undef> with C<Required parameter 'file' is
missing>, a reference with C<Parameter 'file' must be a string>.  Names that
start with a space, C<< > >> or C<<< >> >>>, and names holding non-ASCII
bytes, are used as given.

=item * Keys and values in any script (accented letters, emoji, combining
marks, bidirectional controls) read back unchanged.

=back

=cut

sub export {
	my ($self, $plan, $file) = @_;

	my %args;
	$args{plan} = $plan if defined $plan;
	$args{file} = $file if defined $file;

	my $params = Params::Validate::Strict::validate_strict({
		args => \%args,
		schema => {
			plan => { type => 'hashref' },
			file => { type => 'string', min => 1 },
		}
	});

	# YAML::XS::DumpFile reads leading spaces and '>' or '>>' as an
	# output mode, so such a name is made explicitly relative
	my $path = $params->{file};
	$path = File::Spec->catfile(File::Spec->curdir, $path)
		if $path =~ /^[\s>]/ && !File::Spec->file_name_is_absolute($path);

	# DumpFile only warns when the file cannot be closed, which is where
	# a full disk shows up, so that warning is turned into an error
	my $write_error;
	{
		local $SIG{__WARN__} = sub {
			if($_[0] =~ /unable to close filehandle \S+ properly: (.*?) at /s) {
				$write_error //= $1;
				return;
			}
			warn @_;
		};
		YAML::XS::DumpFile($path, $params->{plan});
	}
	croak "Cannot write $params->{file}: $write_error" if defined $write_error;

	return;
}

1;

__END__

=head1 FORMAL SPECIFICATION

=head2 export

    ┌─ Export ──────────────────────────────────────────
    │ plan? : HASHREF
    │ file? : PATH
    ├───────────────────────────────────────────────────
    │ pre   plan? ≠ undef ∧ file? ≠ undef ∧ #file? ≥ 1
    │       dir(file?) exists ∧ file? can be written
    │ post  content′(file?) = YAML of plan?
    │       result! = undef
    └───────────────────────────────────────────────────

    file? cannot be created            ⇒ croak 'Can't open ... for output'
    file? cannot be written in full    ⇒ croak 'Cannot write ...'

=cut
