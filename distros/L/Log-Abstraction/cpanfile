# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.016';

requires 'Carp';
requires 'Config::Abstraction', '0.46';
requires 'ExtUtils::MakeMaker', '6.64';   # Minimum version for TEST_REQUIRES
requires 'File::Basename';
requires 'IO::Handle';   # autoflush on open log files
requires 'IPC::System::Simple';
requires 'JSON::MaybeXS';
requires 'Log::Log4perl';
requires 'MIME::Base64';   # non-ASCII email
requires 'MIME::QuotedPrint';
requires 'POSIX';
requires 'Params::Get', '0.18';
requires 'Readonly';
requires 'Readonly::Values::Syslog', '0.04';
requires 'Return::Set', '0.04';
requires 'Scalar::Util';
requires 'Socket';
requires 'Sub::Private', '0.07';
requires 'Sys::Syslog', '0.28';
requires 'Time::HiRes';
requires 'Time::Local';
requires 'autodie';
requires 'parent';   # the Log::Abstraction::Backend::* classes
recommends 'Email::Sender::Simple';
recommends 'Email::Sender::Transport::SMTP';
recommends 'Email::Simple';   # sendmail backend
recommends 'Mail::DKIM';   # DKIM signing in the sendmail backend
recommends 'Log::Any';   # Log::Any::Adapter::Abstraction, log_any backend
recommends 'Log::Dispatch';   # log_dispatch backend

on 'test' => sub {
	requires 'Config';
	requires 'Data::Dumper';
	requires 'Encode';
	requires 'File::Path';
	requires 'File::Spec';
	requires 'File::Temp';
	requires 'IPC::Open3';
	requires 'JSON::PP';
	requires 'POSIX';
	requires 'Test::DescribeMe';
	requires 'Test::Memory::Cycle';
	requires 'Test::Mockingbird', '0.15';
	requires 'Test::Most';
	requires 'Test::Needs';
	requires 'Test::Returns';
	requires 'YAML::XS';
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Pod::Coverage', '0.18';
	requires 'Test::CPAN::Changes', '0.4';
	requires 'Test::Carp';
	requires 'Test::CheckManifest', '0.9';
	requires 'Test::Compile';
	requires 'Test::EOF';
	requires 'Test::EOL';
	requires 'Test::Kwalitee';
	requires 'Test::Pod', '1.22';
	requires 'Test::Pod::Coverage', '1.08';
	requires 'Test::Pod::Spelling::CommonMistakes';
	requires 'Test::Spelling::Comment', '0.002';
	requires 'Test::Synopsis';
};
