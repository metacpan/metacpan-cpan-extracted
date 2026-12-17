# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.010';

requires 'Digest::SHA';
requires 'File::Path';
requires 'File::Spec';
requires 'IO::Socket::INET';
requires 'JSON::PP';
requires 'MIME::Base64';
requires 'MIME::QuotedPrint';
requires 'Object::Configure', '0.28';
requires 'POSIX';
requires 'Params::Get';
requires 'Params::Validate::Strict', '0.44';
requires 'Readonly';
requires 'Readonly::Values::Months';
requires 'Socket';
requires 'Sub::Private', '0.05';
requires 'Sub::Protected', '0.02';
requires 'Time::Piece';
requires 'XML::PP';
requires 'autodie';
recommends 'AnyEvent::DNS';
recommends 'CHI';
recommends 'Domain::PublicSuffix';
recommends 'HTML::LinkExtor';
recommends 'IO::Socket::IP';
recommends 'LWP::ConnCache';
recommends 'LWP::UserAgent';
recommends 'Net::DNS';

on 'configure' => sub {
	requires 'ExtUtils::MakeMaker', '6.64';   # Minimum version for TEST_REQUIRES
};

on 'test' => sub {
	requires 'FindBin';
	requires 'IPC::System::Simple';
	requires 'MIME::Base64';
	requires 'MIME::QuotedPrint';
	requires 'POSIX';
	requires 'Scalar::Util';
	requires 'Test::DescribeMe';
	requires 'Test::Mockingbird', '0.15';
	requires 'Test::Most';
	requires 'Test::Needs';
	requires 'Test::Permissions';
	requires 'Test::Returns';
	requires 'Test::Which';
	requires 'Test::Without::Module';
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
};
