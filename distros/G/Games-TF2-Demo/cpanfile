requires 'perl', '5.026';

requires 'Encode';
requires 'Exception::Class';
requires 'Feature::Compat::Try';
requires 'IO::Select';
requires 'IO::Socket::IP';
requires 'Math::BigInt';
requires 'Object::Pad', '0.800';
requires 'Readonly';
requires 'Scalar::Util';
requires 'Socket';
requires 'Time::HiRes';
requires 'XSLoader';

on configure => sub {
	requires 'ExtUtils::CppGuess', '0.22';    # cpp_standard_flag
	requires 'ExtUtils::MakeMaker', '7.12';    # XSMULTI
};

on test => sub {
	requires 'Test2::V0';
};

# The maintainer tools in tools/ (make readme, tools/tidy), perlcritic and
# cpan-upload (make release).
on develop => sub {
	requires 'CPAN::Uploader';
	requires 'Perl::Critic';
	requires 'Perl::Tidy', '20250214';
	requires 'Pod::Markdown';
};
