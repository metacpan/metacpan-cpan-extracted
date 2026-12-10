#!/usr/bin/env perl

# Black-box unit tests: one or more subtests per public routine, written from
# the routine's POD (Purpose, Args, Returns, Side Effects and MESSAGES) rather
# than from its code.  Modules appear in dependency order, so a failure in an
# early section explains failures further down.
#
# Strategy:
#   * Every documented return state and every documented message is listed
#     in %LEDGER below before any test runs.  A subtest that provokes one
#     calls covered(), which deletes it from the ledger.  The last test fails
#     if anything is left, so a POD promise nobody tested cannot hide.
#   * Failure states are reached through the real filesystem where it can
#     produce them (a read-only directory, /dev/full, a missing file) and
#     through Test::Mockingbird where it cannot (a validator that dies, a
#     utime that is unimplemented on this platform).
#   * Errors are compared as whole strings after strip_location(), because
#     the catalogue text is what a person sees.
#   * keeps_globals() wraps calls to prove a routine leaves $_, $@ and a
#     running alarm() as it found them.
#
# White-box tests of the private helpers are in t/function.t.

use strict;
use warnings;

use Cwd ();
use Digest::SHA ();
use Errno qw(ENOENT);
use File::Basename qw(basename);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use POSIX ();
use Readonly;
use Scalar::Util ();
use Test::Mockingbird;
use Test::Most;
use Test::Returns;
use Time::HiRes ();

BEGIN {
	# Messages are compared in English whatever the tester's locale is.
	$ENV{FILESYNC_LANG} = 'en';
	delete $ENV{FILESYNC_TRACE};
}

use App::FileSync::Platform;
use App::FileSync qw(
	json_encode json_decode validate_relpath validate_repo_name validate_client_id
	parse_since parse_until format_utc split_name name_with_suffix conflict_name
);
use App::FileSync::Args qw(named positional with_options);
use App::FileSync::Admin;
use App::FileSync::Base;
use App::FileSync::CLI;
use App::FileSync::Client;
use App::FileSync::Server;
use App::FileSync::Store;
use App::FileSync::Snapshot;
use App::FileSync::Trash;
use App::FileSync::Process;
use App::FileSync::Protocol;
use App::FileSync::Transport::Local;
use App::FileSync::Transport::SSH;
use App::FileSync::Config;
use App::FileSync::Settings;
use App::FileSync::Delta;
use App::FileSync::Ignore;
use App::FileSync::Lock;
use App::FileSync::Merge;
use App::FileSync::Scan;
use App::FileSync::Verify;
use App::FileSync::I18N qw(message throw warning os_error strip_location);
use App::FileSync::IO qw(
	open_file read_text temp_file write_atomic install_file clear_target
	set_mtime sha256_file list_dir copy_preserving append_line ensure_dir
);

# Values shared by many subtests, named so a reader sees what each is for.
Readonly my %CONFIG => (
	sentinel      => 'sentinel: must survive the call',
	alarm_seconds => 300,
	win32         => 'MSWin32',
	linux         => 'linux',
	v5_42         => '5.042003',
	v5_40         => '5.040001',
	v5_43         => '5.043000',
	test_language => 'tst',
	routine       => 'Test::routine',
	read_only     => oct('555'),
	writable      => oct('755'),
	file_mode     => oct('640'),
	mode_mask     => oct('777'),
	mtime         => 1_700_000_000.5,
	mtime_slack   => 0.01,
	whole_mtime   => 1_600_000_000,
	day_epoch     => 1_792_627_200,
	day_last      => 1_792_713_599,
	conflict_time => 1_792_664_100,
	max_path      => 4096,
	max_component => 255,
	max_id        => 64,
	conflict_max  => 200,
	sha_hex       => qr/\A[0-9a-f]{64}\z/,
	utc_stamp     => qr/\A\d{8}T\d{6}Z\z/,
	temp_prefix   => '.filesync-tmp-',
	dev_full      => '/dev/full',
);

# Every documented return state and message, by "Module::routine/state".
# Subtests delete entries as they provoke them; the final test fails if any
# remain.
my %LEDGER = map { $_ => 1 } (
	# App::FileSync::Platform
	'Platform::wants_plain_end_of_scope_hook/1',
	'Platform::wants_plain_end_of_scope_hook/0',
	'Platform::use_plain_end_of_scope_hook/1',
	'Platform::use_plain_end_of_scope_hook/0',

	# App::FileSync::I18N
	'I18N::register/language',
	'I18N::register/i18n.bad_language',
	'I18N::register/i18n.bad_catalogue',
	'I18N::unregister/1',
	'I18N::unregister/0',
	'I18N::parse_locale/language_and_country',
	'I18N::parse_locale/country_only',
	'I18N::parse_locale/neither',
	'I18N::country_language/language',
	'I18N::country_language/undef',
	'I18N::language/wanted',
	'I18N::language/config',
	'I18N::language/environment',
	'I18N::language/country',
	'I18N::language/fallback',
	'I18N::message/rendered',
	'I18N::message/plural',
	'I18N::message/gender',
	'I18N::message/unknown_key',
	'I18N::throw/croak',
	'I18N::throw/confess',
	'I18N::warning/1',
	'I18N::os_error/exception',
	'I18N::os_error/errno',
	'I18N::strip_location/croak',
	'I18N::strip_location/confess',
	'I18N::strip_location/die',
	'I18N::strip_location/undef',

	# App::FileSync::Base
	'Base::i18n/string',
	'Base::language/value',
	'Base::language/undef',

	# App::FileSync::Args
	'Args::named/hashref',
	'Args::named/empty',
	(map { "Args::named/args.$_" } qw(
		unknown missing not_number not_integer too_small too_large too_short
		too_long too_few too_many not_one_of bad_form invalid
	)),
	'Args::positional/hashref',
	'Args::positional/args.extra',
	'Args::positional/named_messages',
	'Args::with_options/returns',
	'Args::with_options/option_named',
	'Args::with_options/restored',

	# App::FileSync::IO
	'IO::open_file/handle',
	'IO::open_file/io.read',
	'IO::open_file/io.write',
	'IO::open_file/io.append',
	'IO::read_text/contents',
	'IO::read_text/empty',
	'IO::read_text/io.read',
	'IO::temp_file/pair',
	'IO::temp_file/io.mkdir',
	'IO::temp_file/io.temp',
	'IO::write_atomic/1',
	'IO::write_atomic/io.temp',
	'IO::write_atomic/io.write',
	'IO::write_atomic/io.rename',
	'IO::install_file/target',
	'IO::install_file/io.remove',
	'IO::install_file/io.replace_dir',
	'IO::install_file/io.rename',
	'IO::clear_target/1',
	'IO::clear_target/io.remove',
	'IO::clear_target/io.replace_dir',
	'IO::set_mtime/1',
	'IO::set_mtime/undef_mtime',
	'IO::set_mtime/whole_seconds',
	'IO::set_mtime/io.utime',
	'IO::sha256_file/hex',
	'IO::sha256_file/undef',
	'IO::list_dir/arrayref',
	'IO::list_dir/undef',
	'IO::copy_preserving/1',
	'IO::copy_preserving/io.copy',
	'IO::append_line/1',
	'IO::append_line/torn_line',
	'IO::append_line/io.append',
	'IO::ensure_dir/directory',
	'IO::ensure_dir/io.mkdir',

	# App::FileSync
	'FileSync::json_encode/text',
	'FileSync::json_encode/ascii',
	'FileSync::json_encode/error',
	'FileSync::json_decode/value',
	'FileSync::json_decode/bytes',
	'FileSync::json_decode/error',
	'FileSync::validate_relpath/ok',
	(map { "FileSync::validate_relpath/path.$_" } qw(
		missing not_text empty too_long absolute drive backslash nul control
		empty_component dot_component parent_component component_too_long
	)),
	'FileSync::validate_repo_name/ok',
	'FileSync::validate_client_id/ok',
	(map { "FileSync::validate_id/id.$_" } qw(missing not_text empty too_long bad)),
	'FileSync::parse_since/epoch',
	'FileSync::parse_since/date',
	'FileSync::parse_since/undef',
	'FileSync::parse_since/when.bad',
	'FileSync::parse_until/epoch',
	'FileSync::parse_until/date',
	'FileSync::parse_until/undef',
	'FileSync::parse_until/when.bad',
	'FileSync::format_utc/epoch',
	'FileSync::format_utc/now',
	'FileSync::split_name/parts',
	'FileSync::name_with_suffix/name',
	'FileSync::conflict_name/name',
	'FileSync::conflict_name/unknown_client',
	'FileSync::conflict_name/truncated',
	'FileSync::conflict_name/long_extension',


	# App::FileSync::Lock
	'Lock::acquire/handle',
	'Lock::acquire/undef',
	'Lock::acquire/args.missing',
	'Lock::acquire/io.append',

	# App::FileSync::Ignore
	'Ignore::new/object',
	'Ignore::new/args.invalid',
	'Ignore::match/1',
	'Ignore::match/0',

	# App::FileSync::Scan
	'Scan::scan/result',
	'Scan::scan/cached',
	'Scan::scan/empty_dir',
	'Scan::scan/ignored',
	(map { "Scan::scan/scan.$_" } qw(unreadable cannot_stat cannot_list symlink special)),
	'Scan::scan/root_unreadable',
	'Scan::scan/args.missing',
	'Scan::clean_stale_temps/count',
	'Scan::clean_stale_temps/no_root',

	# App::FileSync::Verify
	'Verify::verify/ok',
	'Verify::verify/modified',
	'Verify::verify/verify.type_changed',
	'Verify::verify/sampled',
	'Verify::verify/deep',
	'Verify::verify/missing',
	'Verify::verify/extra',
	'Verify::verify/verify.no_root',

	# App::FileSync::Merge
	'Merge::plan/no_action',
	'Merge::plan/delete_remote',
	'Merge::plan/delete_local',
	'Merge::plan/pull',
	'Merge::plan/push',
	'Merge::plan/conflict',
	'Merge::plan/ordered',
	(map { "Merge::plan/merge.$_" } qw(
		deleted_changed changed_deleted conflict_copy conflict_dir replica_overwritten replica_removed
	)),
	'Merge::plan/replica',
	'Merge::check_delete_limit/undef',
	'Merge::check_delete_limit/merge.too_many',
	'Merge::check_delete_limit/merge.too_many_percent',

	# App::FileSync::Delta
	'Delta::block_size/default',
	'Delta::block_size/larger',
	'Delta::block_size/capped',
	'Delta::signature/signature',
	'Delta::signature/undef',
	'Delta::signature/io.read',
	'Delta::encode_signature/bytes',
	'Delta::decode_signature/blocks',
	'Delta::decode_signature/delta.bad_count',
	'Delta::decode_signature/delta.bad_length',
	'Delta::diff/stats',
	'Delta::diff/delta.no_output',
	'Delta::diff/delta.no_block',
	'Delta::diff/delta.bad_block',
	'Delta::diff/delta.write',
	'Delta::diff/io.read',
	'Delta::write_copy/1',
	'Delta::write_literal/1',
	'Delta::write_literal/empty',
	'Delta::write_literal/delta.write',
	'Delta::read_op/copy',
	'Delta::read_op/literal',
	'Delta::read_op/end',
	'Delta::read_op/delta.read',
	'Delta::read_op/delta.bad_record',
	'Delta::read_op/io.short',
	'Delta::apply/size',
	'Delta::apply/io.read',
	'Delta::apply/io.seek',
	'Delta::apply/io.short',
	'Delta::apply/delta.write_restored',
	'Delta::read_exact/bytes',
	'Delta::read_exact/io.read',
	'Delta::read_exact/io.short',

	# App::FileSync::Config
	'Config::home_dir/filesync_home',
	'Config::home_dir/home',
	'Config::home_dir/config.no_home',
	'Config::client_config_path/explicit',
	'Config::client_config_path/default',
	'Config::client_config_path/config.no_home',
	'Config::default_client_config/hashref',
	'Config::load_client/config',
	'Config::load_client/default',
	'Config::load_client/config.parse',
	'Config::load_client/config.not_object',
	'Config::load_client/io.read',
	'Config::save_client/path',
	'Config::save_client/io.temp',
	'Config::repo_meta_dir/path',
	'Config::repo_config_path/path',
	'Config::default_repo_config/hashref',
	'Config::default_repo_config/args.missing',
	'Config::load_repo/config',
	'Config::load_repo/config.bad_repo',
	'Config::load_repo/config.no_repo',
	'Config::load_repo/config.parse',
	'Config::load_repo/config.not_object',
	'Config::load_repo/io.read',
	'Config::save_repo/path',
	'Config::save_repo/config.bad_repo',
	'Config::save_repo/io.mkdir',

	# App::FileSync::Settings
	'Settings::config_file/given',
	'Settings::config_file/found',
	'Settings::config_file/undef',
	'Settings::load/defaults',
	'Settings::load/file',
	'Settings::load/env',
	'Settings::load/missing_file',
	'Settings::load/args.invalid',
	'Settings::explain/default',
	'Settings::explain/file',
	'Settings::explain/env',
	'Settings::explain/merged',
	'Settings::explain_repos/repo',
	'Settings::explain_repos/process',
	'Settings::explain_repos/default',
	'Settings::explain_repos/local',
	'Settings::explain_repos/args.invalid',
	'Settings::logger/logger',
	'Settings::logger/verbose',
	'Settings::logger/quiet',
	'Settings::logger/log_file',
	'Settings::logger/settings.bad_level',
	'Settings::logger/io.mkdir',

	# App::FileSync::Protocol
	'Protocol::new/object',
	'Protocol::new/args.missing',
	'Protocol::new/args.invalid',
	'Protocol::send/1',
	'Protocol::send/protocol.closed',
	'Protocol::send/protocol.write_failed',
	'Protocol::recv/message',
	'Protocol::recv/protocol.malformed',
	'Protocol::recv/protocol.not_object',
	'Protocol::recv/protocol.eof',
	'Protocol::recv/protocol.read_failed',
	'Protocol::send_bytes/1',
	'Protocol::send_bytes/nothing',
	'Protocol::send_data/plain',
	'Protocol::send_data/compressed',
	'Protocol::read_data/payload',
	'Protocol::read_data/protocol.bad_length',
	'Protocol::read_data/protocol.inflate',
	'Protocol::read_data/protocol.corrupt',
	'Protocol::read_data/protocol.too_large',
	'Protocol::read_line/line',
	'Protocol::read_line/protocol.line_too_long',
	'Protocol::read_bytes/bytes',
	'Protocol::read_bytes/protocol.negative',
	'Protocol::bytes_sent/count',
	'Protocol::bytes_received/count',
	'Protocol::transport_failed/0',
	'Protocol::transport_failed/1',
	'Protocol::close/1',
	'Protocol::close/again',
	'Protocol::language',

	# App::FileSync::Process
	'Process::spawn/child',
	'Process::spawn/process.spawn',
	'Process::spawn/args.missing',
	($^O eq 'MSWin32' ? ('Process::spawn/process.inherit') : ()),
	'Process::reap/exited',
	'Process::reap/killed',
	'Process::reap/already_reaped',
	'Process::reap/args.missing',

	# App::FileSync::Transport::Local
	'Local::new/transport',
	'Local::new/transport.missing',
	'Local::reader/handle',
	'Local::writer/handle',
	'Local::close/1',
	'Local::close/stops_server',
	'Local::error_text/empty',

	# App::FileSync::Transport::SSH
	'SSH::new/transport',
	'SSH::new/transport.missing',
	'SSH::new/transport.bad_value',
	'SSH::new/transport.bad_id',
	'SSH::new/io.write',
	'SSH::reader/handle',
	'SSH::writer/handle',
	'SSH::command/argv',
	'SSH::exit_status/undef',
	'SSH::exit_status/status',
	'SSH::close/1',
	'SSH::close/0',
	'SSH::close/killed',
	'SSH::close/again',
	'SSH::error_text/text',
	'SSH::valid_server/1',
	'SSH::valid_server/0',
	'SSH::valid_program/1',
	'SSH::valid_program/0',

	# App::FileSync::Trash
	'Trash::move_to_trash/file',
	'Trash::move_to_trash/directory',
	'Trash::move_to_trash/suffix',
	'Trash::move_to_trash/cross_device',
	'Trash::move_to_trash/undone',
	'Trash::move_to_trash/trash.move',
	'Trash::move_to_trash/io.mkdir',
	'Trash::move_to_trash/path.unsafe',
	'Trash::prune/removed',
	'Trash::prune/dry_run',
	'Trash::prune/disabled',
	'Trash::prune/unremovable',
	'Trash::versions/newest_first',
	'Trash::versions/none',
	'Trash::versions/args.missing',
	'Trash::versions/path.unsafe',
	'Trash::restore/file',
	'Trash::restore/directory',
	'Trash::restore/trash.missing',
	'Trash::restore/trash.exists',
	'Trash::restore/trash.cannot_stat',
	'Trash::restore/trash.not_regular',
	'Trash::restore/io.copy',
	'Trash::date_of/date',
	'Trash::date_of/undef',
	'Trash::version_info/info',
	'Trash::version_info/gone',

	# App::FileSync::Snapshot
	'Snapshot::snapshot_root/path',
	'Snapshot::snapshot_root/snapshot.no_root',
	'Snapshot::date_for_epoch/date',
	'Snapshot::is_date/1',
	'Snapshot::is_date/0',
	'Snapshot::default_mode/mode',
	'Snapshot::create/created',
	'Snapshot::create/exists',
	'Snapshot::create/copy',
	'Snapshot::create/snapshot.not_dir',
	'Snapshot::create/snapshot.bad_date',
	'Snapshot::create/snapshot.bad_mode',
	'Snapshot::create/snapshot.read',
	'Snapshot::create/snapshot.failed',
	'Snapshot::create/io.copy',
	'Snapshot::list/snapshots',
	'Snapshot::list/none',
	'Snapshot::list/snapshot.read',
	'Snapshot::prune/pruned',
	'Snapshot::prune/kept',
	'Snapshot::prune/dry_run',
	'Snapshot::prune/snapshot.remove',
	'Snapshot::restore/whole',
	'Snapshot::restore/paths',
	'Snapshot::restore/dry_run',
	'Snapshot::restore/replaced',
	(map { "Snapshot::restore/snapshot.$_" } qw(
		need_date bad_date none need_to to_not_dir unsafe no_path not_regular cannot_stat replace
	)),

	# App::FileSync::Store
	'Store::new/object',
	'Store::new/args.missing',
	'Store::new/store.bad_repo',
	'Store::new/config.no_repo',
	'Store::paths/accessors',
	'Store::base_path/path',
	'Store::base_path/store.bad_client',
	'Store::acquire_lock/handle',
	'Store::acquire_lock/undef',
	'Store::acquire_lock/io.append',
	'Store::abs_path/path',
	'Store::abs_path/path.unsafe',
	'Store::abs_path/store.symlink',
	'Store::index/round_trip',
	'Store::index/empty',
	'Store::index/config.parse',
	'Store::index/io.write',
	'Store::walk_master/result',
	'Store::walk_master/store.no_master',
	'Store::ensure_parent/directory',
	'Store::ensure_parent/io.mkdir',
	'Store::temp_file/pair',
	'Store::temp_file/io.temp',
	'Store::commit_temp/path',
	'Store::commit_temp/io.replace_dir',
	'Store::move_to_trash/path',
	'Store::move_to_trash/undef',
	'Store::clean_stale_temps/count',
	'Store::clean_stale_temps/no_master',
	'Store::prune_trash/removed',
	'Store::prune_trash/forever',
	'Store::journal/1',
	'Store::journal/io.append',
	'Store::language',

	# App::FileSync::Admin
	'Admin::new/object',
	'Admin::new/args.invalid',
	'Admin::root/path',
	'Admin::repo_create/created',
	'Admin::repo_create/limits',
	'Admin::repo_create/admin.bad_repo',
	'Admin::repo_create/admin.repo_exists',
	'Admin::repo_create/admin.root_unwritable',
	'Admin::repo_list/names',
	'Admin::repo_list/empty',
	'Admin::repo_show/details',
	'Admin::repo_show/admin.bad_repo',
	'Admin::repo_show/config.no_repo',
	'Admin::client_allow/allowed',
	'Admin::client_allow/admin.bad_client',
	'Admin::client_allow/admin.bad_role',
	'Admin::client_allow/admin.bad_repo',
	'Admin::client_allow/config.no_repo',
	'Admin::client_list/clients',
	'Admin::client_list/config.no_repo',
	'Admin::client_forget/removed',
	'Admin::client_forget/absent',
	'Admin::client_forget/store.bad_client',
	'Admin::client_forget/io.remove',
	'Admin::journal_dir/path',
	'Admin::journal_dir/config.no_repo',
	'Admin::journal_read/events',
	'Admin::journal_read/filters',
	'Admin::journal_read/torn_line',
	'Admin::journal_read/when.bad',
	'Admin::journal_read/io.read',
	'Admin::verify/report',
	'Admin::verify/config.no_repo',
	'Admin::reindex/written',
	'Admin::reindex/dry_run',
	'Admin::reindex/admin.locked',
	'Admin::reindex/config.no_repo',
	'Admin::restore/list',
	'Admin::restore/into_master',
	'Admin::restore/export',
	(map { "Admin::restore/admin.$_" } qw(unsafe_path no_versions bad_date no_version_on not_dir exists)),
	'Admin::restore/store.symlink',

	# App::FileSync::Server
	'Server::new/object',
	(map { "Server::new/server.$_" } qw(missing bad_role bad_id no_connection)),
	'Server::run/1',
	'Server::run/0',
	'Server::run/dry_run',
	'Server::run/journal_failure',
	'Server::run/journal_locked',
	'Server::run/no_journal_before_repo',
	'Server::run/paths_hidden',
	(map { "Server::run/server.$_" } qw(locked not_allowed wrong_role proto pinned unknown)),
	(map { "Server::session/server.$_" } qw(
		manifest_list manifest_entry manifest_path manifest_field refused unplanned not_planned bad_field
		conflict_name conflict_unsafe conflict_same conflict_exists conflict_move bad_ack busy no_put
		too_large overflow hash_mismatch size_mismatch no_delta bad_copy bad_signature no_signature
		cannot_stat not_file unfinished
	)),
	'Server::validate_forced_command/1',
	(map { "Server::validate_forced_command/forced.$_" } qw(program argument no_value flag proto pinned)),

	# App::FileSync::Client
	'Client::new/object',
	'Client::new/client.no_config',
	'Client::new/client.bad_name',
	'Client::sync/result',
	'Client::sync/dry_run',
	'Client::sync/warnings',
	'Client::sync/locked_here',
	'Client::sync/locked_server',
	'Client::sync/recorded',
	(map { "Client::sync/client.$_" } qw(no_repo bad_root no_marker no_client_id refused req hash_mismatch symlink unreadable_delete)),
	'Client::log/runs',
	'Client::log/filters',
	'Client::log/torn_line',
	'Client::log/when.bad',
	'Client::log/io.read',
	'Client::verify/report',
	'Client::verify/client.bad_root',
	'Client::verify/client.no_marker',
	'Client::restore/list',
	'Client::restore/restored',
	'Client::restore/legacy',
	(map { "Client::restore/client.$_" } qw(unsafe no_versions not_dir exists)),
	'Client::snapshot_create/created',
	'Client::snapshot_create/locked',
	'Client::snapshot_create/client.not_replica',
	'Client::snapshot_list/snapshots',
	'Client::snapshot_list/client.no_repo',
	'Client::snapshot_restore/restored',
	'Client::snapshot_restore/locked',
	'Client::paths/cache_log',
	'Client::paths/config.no_home',
	'Client::cache/entries',
	'Client::cache/empty',

	# App::FileSync::CLI
	'CLI::run_client/0',
	'CLI::run_client/1',
	'CLI::run_client/passthrough',
	'CLI::run_admin/0',
	'CLI::run_admin/1',
	'CLI::run_server/0',
	'CLI::run_server/1',
	(map { "CLI::messages/cli.$_" } qw(unknown_command unknown_snapshot admin.unknown_verb admin.root_value usage unexpected required
		no_repos no_repo need_repo)),
	(map { "CLI::init/cli.init.$_" } qw(bad_id bad_role bad_mode bad_transport need_server_root need_server bad_server no_known_hosts
		accept_ssh_only bad_root done)),
	(map { "CLI::run_server/cli.server.$_" } qw(bad_role proto forced tty)),
	# ==== MORE LEDGER ====
);

# covered($state, ...)
# Purpose: mark ledger states as tested.  A state the ledger does not hold is
# a typo in a test, which would otherwise leave the real state untested.
sub covered {
	for my $state (@_) {
		ok(delete $LEDGER{$state}, "ledger: $state") or diag("not in the ledger (or covered twice): $state");
	}
	return;
}

# skip_states($why, $count, @states)
# Purpose: skip a block whose states cannot be provoked on this platform (or
# as this user), taking them out of the ledger so the skip is not reported as
# a gap.  Call it inside a SKIP block; it leaves the block.
sub skip_states {
	my ($why, $count, @states) = @_;

	delete @LEDGER{@states};
	verbose("skipped $_: $why") for @states;
	skip($why, $count);
	return;
}

# keeps_globals($name, $code)
# Purpose: run $code and prove it left $_, $@ and a pending alarm() alone.
# Returns what $code returned, in list context.
sub keeps_globals {
	my ($name, $code) = @_;

	local $_ = $CONFIG{sentinel};
	local $@ = $CONFIG{sentinel};
	alarm($CONFIG{alarm_seconds});
	my @result = $code->();
	my $left = alarm(0);

	is($_, $CONFIG{sentinel}, "$name leaves \$_ alone");
	is($@, $CONFIG{sentinel}, "$name leaves \$\@ alone");
	SKIP: {
		# Windows emulates alarm() with a timer and always reports 0 left, so
		# whether the call cancelled it cannot be seen there.
		skip "alarm() reports no time left on Windows", 1 if $^O eq $CONFIG{win32};
		ok($left > 0 && $left <= $CONFIG{alarm_seconds}, "$name leaves a pending alarm running")
			or diag("alarm left: $left");
	}

	return @result;
}

# error_of($code)
# Purpose: the text a person would see for the error $code raises.
sub error_of {
	my ($code) = @_;

	return eval { $code->(); 1 } ? undef : strip_location($@);
}

# verbose(@lines): diag only under prove -v.
sub verbose {
	diag(@_) if $ENV{TEST_VERBOSE};
	return;
}

my $SCRATCH = tempdir(CLEANUP => 1);

# A directory this process cannot write to.  Permissions mean nothing to
# root or on Windows, so tests that need one skip there.
sub read_only_dir {
	my ($name) = @_;

	my $dir = File::Spec->catdir($SCRATCH, $name);
	make_path($dir);
	chmod $CONFIG{read_only}, $dir;
	return $dir;
}

Readonly my $CAN_DENY => ($^O ne $CONFIG{win32} && $> != 0);

# ============================================================================
# App::FileSync::Platform
# ============================================================================

subtest 'Platform::wants_plain_end_of_scope_hook' => sub {
	# The POD names one interpreter: MSWin32 with a 5.42.x version.  Every
	# neighbour of that point (other OS, 5.40, 5.43, junk, undef) must say 0.
	my $wants = \&App::FileSync::Platform::wants_plain_end_of_scope_hook;

	is($wants->($CONFIG{win32}, $CONFIG{v5_42}), 1, 'MSWin32 5.42 wants the plain hook');
	returns_ok($wants->($CONFIG{win32}, $CONFIG{v5_42}), { type => 'integer', min => 0, max => 1 }, 'answers 0 or 1');
	covered('Platform::wants_plain_end_of_scope_hook/1');

	is($wants->($CONFIG{linux}, $CONFIG{v5_42}), 0, 'another OS does not');
	is($wants->($CONFIG{win32}, $CONFIG{v5_40}), 0, 'an older Perl does not');
	is($wants->($CONFIG{win32}, $CONFIG{v5_43}), 0, 'a newer Perl does not');
	is($wants->($CONFIG{win32}, 'v5.42.0'), 0, 'a non-numeric version does not');
	is($wants->(undef, undef), 0, 'nothing given: no');
	covered('Platform::wants_plain_end_of_scope_hook/0');

	keeps_globals('wants_plain_end_of_scope_hook', sub { $wants->($CONFIG{win32}, $CONFIG{v5_42}) });
};

subtest 'Platform::use_plain_end_of_scope_hook' => sub {
	# Side effect per POD: sets the variable to PP only when it is unset and
	# the interpreter wants it; a value already there always wins.
	my $use = \&App::FileSync::Platform::use_plain_end_of_scope_hook;
	local $ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION};

	delete $ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION};
	is($use->($CONFIG{win32}, $CONFIG{v5_42}), 1, 'sets the variable for MSWin32 5.42');
	is($ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION}, 'PP', '... to PP');
	covered('Platform::use_plain_end_of_scope_hook/1');

	$ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION} = 'XS';
	is($use->($CONFIG{win32}, $CONFIG{v5_42}), 0, 'an implementation already chosen wins');
	is($ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION}, 'XS', '... and is left alone');

	delete $ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION};
	is($use->($CONFIG{linux}, $CONFIG{v5_42}), 0, 'another OS is left alone');
	ok(!exists $ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION}, '... and the variable stays unset');
	covered('Platform::use_plain_end_of_scope_hook/0');
};

# ============================================================================
# App::FileSync::I18N
# ============================================================================

subtest 'I18N::register and unregister' => sub {
	# register returns the language and makes its entries win; keys it lacks
	# fall back to English.  unregister answers 1 only for a catalogue it
	# actually removed, and never removes English.
	my $register = \&App::FileSync::I18N::register;
	my $unregister = \&App::FileSync::I18N::unregister;

	my ($got) = keeps_globals('register', sub { $register->($CONFIG{test_language}, { 'path.empty' => 'leer' }) });
	is($got, $CONFIG{test_language}, 'returns the language code');
	returns_ok($got, { type => 'string', matches => qr/\A[a-z]{2,3}\z/ }, 'a language code');
	is(message('path.empty', {}, $CONFIG{test_language}), 'leer', 'its entries are used');
	is(message('path.absolute', {}, $CONFIG{test_language}), 'absolute path', 'missing keys fall back to English');
	covered('I18N::register/language');

	is(error_of(sub { $register->('de_DE', {}) }),
		"Bad language code 'de_DE' (want two or three lower-case letters)", 'a locale is not a language code');
	is(error_of(sub { $register->(undef, {}) }),
		"Bad language code '' (want two or three lower-case letters)", 'nor is undef');
	is(error_of(sub { $register->('DE', {}) }),
		"Bad language code 'DE' (want two or three lower-case letters)", 'nor upper case');
	covered('I18N::register/i18n.bad_language');

	is(error_of(sub { $register->('de', [ 'x' ]) }), "The catalogue for 'de' is not a hash", 'entries must be a hash');
	covered('I18N::register/i18n.bad_catalogue');

	is($unregister->($CONFIG{test_language}), 1, 'removing a registered catalogue answers 1');
	is(message('path.empty', {}, $CONFIG{test_language}), 'empty path', 'lookups fall back to English afterwards');
	covered('I18N::unregister/1');

	is($unregister->($CONFIG{test_language}), 0, 'removing it again answers 0');
	is($unregister->('en'), 0, 'English cannot be removed');
	is(message('path.empty', {}, 'en'), 'empty path', '... and still works');
	is($unregister->(undef), 0, 'undef answers 0');
	covered('I18N::unregister/0');
};

subtest 'I18N::parse_locale' => sub {
	# Language lower-cased, country upper-cased, either undef when absent;
	# a bare upper-case pair is a country; C and POSIX carry neither.
	my $parse = \&App::FileSync::I18N::parse_locale;

	is_deeply($parse->('de_DE.UTF-8'), { language => 'de', country => 'DE' }, 'language, country and encoding');
	is_deeply($parse->('EN_gb.utf8'), { language => 'en', country => 'GB' }, 'case is normalised');
	is_deeply($parse->('fr'), { language => 'fr', country => undef }, 'a language alone');
	is_deeply($parse->('sr_RS@latin'), { language => 'sr', country => 'RS' }, 'a modifier is ignored');
	returns_ok($parse->('fr'), { type => 'hashref' }, 'a hashref');
	covered('I18N::parse_locale/language_and_country');

	is_deeply($parse->('DE'), { language => undef, country => 'DE' }, 'a bare upper-case pair is a country');
	covered('I18N::parse_locale/country_only');

	for my $none (qw(C POSIX C.UTF-8), '', undef, 'not a locale') {
		is_deeply($parse->($none), { language => undef, country => undef }, 'no parts in ' . ($none // 'undef'));
	}
	covered('I18N::parse_locale/neither');
};

subtest 'I18N::country_language' => sub {
	my $lookup = \&App::FileSync::I18N::country_language;

	is($lookup->('CN'), 'zh', 'CN speaks zh');
	is($lookup->('fr'), 'fr', 'any case');
	is($lookup->('Gb'), 'en', 'mixed case');
	returns_ok($lookup->('DE'), { type => 'string', matches => qr/\A[a-z]{2}\z/ }, 'a two-letter code');
	covered('I18N::country_language/language');

	is($lookup->('ZZ'), undef, 'an unknown country');
	is($lookup->(undef), undef, 'no country');
	covered('I18N::country_language/undef');
};

subtest 'I18N::language' => sub {
	# Precedence per POD: wanted, then $config{language}, then FILESYNC_LANG,
	# LC_ALL, LC_MESSAGES, LANG; a language without a catalogue tries its
	# country, and anything else is English.
	my $language = \&App::FileSync::I18N::language;
	App::FileSync::I18N::register(de => { 'path.empty' => 'leerer Pfad' });
	local $App::FileSync::I18N::config{language};
	local @ENV{qw(FILESYNC_LANG LC_ALL LC_MESSAGES LANG)};
	delete @ENV{qw(FILESYNC_LANG LC_ALL LC_MESSAGES LANG)};

	is($language->('de_DE.UTF-8'), 'de', 'the wanted locale wins');
	returns_ok($language->('de'), { type => 'string', matches => qr/\A[a-z]{2,3}\z/ }, 'a language code');
	covered('I18N::language/wanted');

	$App::FileSync::I18N::config{language} = 'de';
	$ENV{FILESYNC_LANG} = 'en';
	is($language->(), 'de', 'configuration beats the environment');
	covered('I18N::language/config');
	$App::FileSync::I18N::config{language} = undef;

	is($language->(), 'en', 'FILESYNC_LANG is read');
	delete $ENV{FILESYNC_LANG};
	$ENV{LANG} = 'de_AT.UTF-8';
	is($language->(), 'de', 'LANG is read last');
	$ENV{LC_MESSAGES} = 'en_GB';
	is($language->(), 'en', 'LC_MESSAGES beats LANG');
	$ENV{LC_ALL} = 'de';
	is($language->(), 'de', 'LC_ALL beats LC_MESSAGES');
	covered('I18N::language/environment');

	is($language->('xx_DE'), 'de', 'a language without a catalogue uses its country');
	is($language->('DE'), 'de', 'a bare country');
	covered('I18N::language/country');

	is($language->('xx_ZZ'), 'en', 'nothing matches: English');
	is($language->('ja_JP'), 'en', 'an unregistered language and country: English');
	covered('I18N::language/fallback');

	App::FileSync::I18N::unregister('de');
};

subtest 'I18N::message' => sub {
	# Renders placeholders, chooses plural and gender forms (falling back to
	# "other"), and shows an unknown key with its arguments.
	is(message('path.unsafe', { path => 'a/../b', reason => 'parent path component' }),
		"Unsafe path 'a/../b': parent path component", 'placeholders are filled');
	is(message('path.unsafe', { path => '%{reason}s', reason => 'x' }), "Unsafe path '%{reason}s': x",
		'an argument is not interpolated a second time');
	is(message('path.unsafe'), "Unsafe path '': ", 'missing arguments render empty');
	returns_ok(message('path.empty'), { type => 'string' }, 'a string');
	covered('I18N::message/rendered');

	is(message('word.file', { count => 1 }), '1 file', 'singular');
	is(message('word.file', { count => 3 }), '3 files', 'plural');
	is(message('word.file', { count => 0 }), '0 files', 'zero is plural in English');
	is(message('word.file', {}), '0 files', 'no count renders as 0');
	covered('I18N::message/plural');

	App::FileSync::I18N::register($CONFIG{test_language} => {
		'test.owner' => {
			_by    => 'gender',
			female => '%{name}s owns her repo',
			male   => '%{name}s owns his repo',
			other  => '%{name}s owns their repo',
		},
		'test.percent' => '100%% of %{count}d',
	});
	is(message('test.owner', { name => 'A', gender => 'female' }, $CONFIG{test_language}), 'A owns her repo', 'female');
	is(message('test.owner', { name => 'B', gender => 'male' }, $CONFIG{test_language}), 'B owns his repo', 'male');
	is(message('test.owner', { name => 'C' }, $CONFIG{test_language}), 'C owns their repo', 'no gender: other');
	is(message('test.owner', { name => 'D', gender => 'robot' }, $CONFIG{test_language}), 'D owns their repo', 'unknown gender: other');
	is(message('test.percent', { count => 2 }, $CONFIG{test_language}), '100% of 2', '%% is a literal percent sign');
	covered('I18N::message/gender');
	App::FileSync::I18N::unregister($CONFIG{test_language});

	is(message('no.such.key', { b => 2, a => 1 }), 'no.such.key (a=1, b=2)', 'an unknown key shows its arguments');
	is(message('no.such.key'), 'no.such.key', '... or just itself');
	covered('I18N::message/unknown_key');

	keeps_globals('message', sub { message('word.file', { count => 2 }) });
};

subtest 'I18N::throw' => sub {
	# croak with the rendered message plus the caller's location; with trace
	# on, confess with a stack trace.  strip_location removes either.
	local $App::FileSync::I18N::config{trace} = 0;

	throws_ok { throw('path.empty') } qr/\Aempty path\n at \S+ line \d+\.?\n\z/, 'croaks with a location on its own line';
	like($@, qr/\Q$0\E|unit\.t/, 'the location is the caller');
	is(strip_location($@), 'empty path', 'which strip_location removes');
	is(error_of(sub { throw('path.unsafe', { path => 'x', reason => 'y' }) }), "Unsafe path 'x': y", 'arguments are rendered');
	covered('I18N::throw/croak');

	$App::FileSync::I18N::config{trace} = 1;
	my $outer = sub { throw('path.empty') };
	throws_ok { $outer->() } qr/\Aempty path\n at .+ line \d+\.?\n\t/s, 'with trace on, a stack trace follows';
	is(strip_location($@), 'empty path', 'strip_location removes the trace too');
	covered('I18N::throw/confess');
};

subtest 'I18N::warning' => sub {
	my @warned;
	local $SIG{__WARN__} = sub { push @warned, @_ };

	my ($got) = keeps_globals('warning', sub { warning('path.empty') });
	is($got, 1, 'returns 1');
	is(scalar @warned, 1, 'warns once');
	like($warned[0], qr/\Aempty path\n at \S+ line \d+/, 'the message, then the location on a line of its own');
	is(strip_location($warned[0]), 'empty path', 'strip_location gives the text');
	covered('I18N::warning/1');
};

subtest 'I18N::os_error' => sub {
	# An autodie exception carries its own errno, which wins over $!.
	my $missing = File::Spec->catfile($SCRATCH, 'no-such-dir');
	my $enoent = do { local $! = ENOENT; "$!" };

	eval { use autodie qw(opendir); opendir my $dh, $missing };
	my $exception = $@;
	$! = 0;
	is(os_error($exception), $enoent, 'the errno an autodie exception recorded');
	returns_ok(os_error($exception), { type => 'string' }, 'a string');
	covered('I18N::os_error/exception');

	$! = ENOENT;
	is(os_error(), $enoent, 'without an exception, the current $!');
	$! = ENOENT;
	is(os_error("plain text\n"), $enoent, 'a plain string is not an exception');
	$! = 0;
	is(os_error(), '', 'no error: an empty string');
	covered('I18N::os_error/errno');
};

subtest 'I18N::strip_location' => sub {
	is(strip_location("empty path\n at lib/x.pm line 12.\n"), 'empty path', 'a croak location');
	is(strip_location("a path with at in it line 3\n at lib/x.pm line 12.\n"), 'a path with at in it line 3',
		'text that looks like a location inside the message survives');
	covered('I18N::strip_location/croak');

	is(strip_location("boom\n at lib/x.pm line 12.\n\tmain::f() called at t/x.t line 3\n\tmain::g() called at t/x.t line 9\n"),
		'boom', 'a confess trace');
	covered('I18N::strip_location/confess');

	is(strip_location("died at lib/x.pm line 7.\n"), 'died', 'a die location on the same line');
	is(strip_location("died at (eval 12) line 1.\n"), 'died', 'a string eval');
	is(strip_location("died at (eval 284)[/usr/lib/Fatal.pm:1712] line 146.\n"), 'died', 'autodie generated code');
	is(strip_location("no location\n\n"), 'no location', 'trailing whitespace goes');
	covered('I18N::strip_location/die');

	is(strip_location(undef), '', 'undef is an empty string');
	returns_ok(strip_location(undef), { type => 'string' }, 'a string');
	covered('I18N::strip_location/undef');
};

# ============================================================================
# App::FileSync::Base
# ============================================================================

subtest 'Base::i18n and language' => sub {
	# An object renders in its own language; with none it uses the process
	# default.  language() reports what was configured, undef for none.
	App::FileSync::I18N::register($CONFIG{test_language} => { 'path.empty' => 'leer' });
	my $local = bless { language => $CONFIG{test_language} }, 'App::FileSync::Base';
	my $default = bless {}, 'App::FileSync::Base';

	my ($text) = keeps_globals('i18n', sub { $local->i18n('path.empty') });
	is($text, 'leer', 'rendered in the object language');
	is($default->i18n('path.empty'), 'empty path', 'the process default without one');
	is($default->i18n('word.file', { count => 2 }), '2 files', 'arguments are passed on');
	returns_ok($text, { type => 'string' }, 'a string');
	covered('Base::i18n/string');

	is($local->language, $CONFIG{test_language}, 'the configured language');
	covered('Base::language/value');
	is($default->language, undef, 'undef for the process default');
	covered('Base::language/undef');

	App::FileSync::I18N::unregister($CONFIG{test_language});
};

# ============================================================================
# App::FileSync::Args
# ============================================================================

subtest 'Args::named' => sub {
	# Each documented args.* message is provoked by the smallest schema that
	# can produce it, and checked as the whole sentence a caller sees.
	my $routine = $CONFIG{routine};
	my %schema = (
		count  => { type => 'integer', min => 1, max => 10, optional => 1 },
		ratio  => { type => 'number', optional => 1 },
		name   => { type => 'string', min => 2, max => 4, optional => 1 },
		list   => { type => 'arrayref', min => 1, max => 2, optional => 1 },
		mode   => { type => 'string', memberof => [qw(fast slow)], optional => 1 },
		code   => { type => 'string', matches => qr/\A[a-z]+\z/, optional => 1 },
		flag   => { type => 'boolean', optional => 1 },
		needed => { type => 'string', optional => 1 },
	);
	my $call = sub { named([@_], \%schema, $routine) };

	my ($got) = keeps_globals('named', sub { $call->(count => 3, name => 'abc') });
	is_deeply($got, { count => 3, name => 'abc' }, 'valid arguments come back');
	is_deeply(named([ { count => 2 } ], \%schema, $routine), { count => 2 }, 'a single hashref is accepted');
	returns_ok($got, { type => 'hashref' }, 'a hashref');
	covered('Args::named/hashref');

	is_deeply(named([], \%schema, $routine), {}, 'no arguments: an empty hash');
	covered('Args::named/empty');

	my %expect = (
		unknown     => [ [ colour => 'red' ], "$routine: 'colour' is not a known argument" ],
		not_integer => [ [ count => '1.5' ], "$routine: 'count' must be a whole number, not '1.5'" ],
		not_number  => [ [ ratio => 'lots' ], "$routine: 'ratio' must be a number, not 'lots'" ],
		too_small   => [ [ count => 0 ], "$routine: 'count' must be at least 1, not 0" ],
		too_large   => [ [ count => 11 ], "$routine: 'count' must be no more than 10, not 11" ],
		too_short   => [ [ name => 'a' ], "$routine: 'name' must be at least 2 characters long" ],
		too_long    => [ [ name => 'abcde' ], "$routine: 'name' must be at most 4 characters long" ],
		too_few     => [ [ list => [] ], "$routine: 'list' must have at least 1 entry" ],
		too_many    => [ [ list => [ 1, 2, 3 ] ], "$routine: 'list' must have at most 2 entries" ],
		not_one_of  => [ [ mode => 'medium' ], "$routine: 'mode' must be one of fast, slow, not 'medium'" ],
		bad_form    => [ [ code => 'ABC' ], "$routine: 'code' is not in the expected form: 'ABC'" ],
	);
	for my $key (sort keys %expect) {
		my ($args, $text) = @{ $expect{$key} };
		is(error_of(sub { $call->(@{$args}) }), $text, "args.$key");
		covered("Args::named/args.$key");
	}

	my $required = { needed => { type => 'string' } };
	is(error_of(sub { named([], $required, $routine) }), "$routine: 'needed' is required", 'args.missing');
	covered('Args::named/args.missing');

	# Anything the explanations do not cover is reported in the validator's
	# own words, behind the routine's name.
	my $invalid = error_of(sub { $call->(flag => 'maybe') });
	like($invalid, qr/\A\Q$routine\E: .*\bflag\b/, 'args.invalid names the routine and the parameter');
	verbose("args.invalid: $invalid");
	covered('Args::named/args.invalid');
};

subtest 'Args::positional' => sub {
	# Positions are named in order; missing trailing ones must be optional;
	# too many is args.extra; anything else is reported as for named().
	my $routine = $CONFIG{routine};
	my %schema = (
		root => { type => 'string', min => 1 },
		repo => { type => 'string', min => 1, optional => 1 },
	);

	my ($got) = keeps_globals('positional', sub { positional([ '/srv', 'docs' ], [qw(root repo)], \%schema, $routine) });
	is_deeply($got, { root => '/srv', repo => 'docs' }, 'each position under its name');
	is_deeply(positional([ '/srv' ], [qw(root repo)], \%schema, $routine), { root => '/srv' }, 'an optional trailing argument may be left out');
	returns_ok($got, { type => 'hashref' }, 'a hashref');
	covered('Args::positional/hashref');

	is(error_of(sub { positional([ 1, 2, 3 ], [qw(root repo)], \%schema, $routine) }),
		"$routine: takes at most 2 arguments, not 3", 'args.extra');
	is(error_of(sub { positional([ 1, 2 ], [qw(root)], { root => { type => 'string' } }, $routine) }),
		"$routine: takes at most 1 argument, not 2", 'args.extra, singular');
	covered('Args::positional/args.extra');

	is(error_of(sub { positional([], [qw(root repo)], \%schema, $routine) }), "$routine: 'root' is required",
		'a missing required argument');
	is(error_of(sub { positional([ '' ], [qw(root repo)], \%schema, $routine) }),
		"$routine: 'root' must be at least 1 character long", 'an invalid argument');
	covered('Args::positional/named_messages');
};

subtest 'Args::with_options' => sub {
	# While the code runs, a parameter with an option name is reported by
	# that name; afterwards (even after a die) the routine form returns.
	my $schema = { max_delete_percent => { type => 'integer', max => 100 } };
	my $check = sub { named([ max_delete_percent => 150 ], $schema, 'Admin::repo_create') };

	my ($got) = keeps_globals('with_options', sub { with_options({}, sub { 'from the code' }) });
	is($got, 'from the code', "returns the code's value");
	is_deeply([ with_options({}, sub { (1, 2) }) ], [ 1, 2 ], '... in list context too');
	covered('Args::with_options/returns');

	is(error_of(sub { with_options({ max_delete_percent => '--max-delete-percent' }, $check) }),
		'--max-delete-percent must be no more than 100, not 150', 'the option names the parameter');
	covered('Args::with_options/option_named');

	is(error_of($check), "Admin::repo_create: 'max_delete_percent' must be no more than 100, not 150",
		'the mapping is gone after a die');
	covered('Args::with_options/restored');
};

# ============================================================================
# App::FileSync::IO
# ============================================================================

subtest 'IO::open_file' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	my $path = File::Spec->catfile($dir, 'file');
	my $missing = File::Spec->catfile($dir, 'no', 'such', 'file');
	my $enoent = do { local $! = ENOENT; "$!" };

	my ($fh) = keeps_globals('open_file', sub { open_file($path, '>') });
	ok(defined Scalar::Util::openhandle($fh), 'an open handle');
	print {$fh} "a\r\nb";
	close $fh;
	is(-s $path, 4, 'binary mode: no newline translation');
	my $append = open_file($path, '>>');
	print {$append} 'c';
	close $append;
	is(read_text($path), "a\r\nbc", '>> appends');
	covered('IO::open_file/handle');

	is(error_of(sub { open_file($missing, '<') }), "Cannot read $missing: $enoent", 'io.read');
	covered('IO::open_file/io.read');
	is(error_of(sub { open_file($missing, '>') }), "Cannot write $missing: $enoent", 'io.write');
	covered('IO::open_file/io.write');
	is(error_of(sub { open_file($missing, '>>') }), "Cannot append to $missing: $enoent", 'io.append');
	covered('IO::open_file/io.append');
};

subtest 'IO::read_text' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	my $path = File::Spec->catfile($dir, 'bytes');
	my $bytes = join '', map { chr } 0 .. 255;
	write_atomic($path, $bytes);

	my ($got) = keeps_globals('read_text', sub { read_text($path) });
	is($got, $bytes, 'every byte comes back unchanged');
	ok(!utf8::is_utf8($got), 'as bytes');
	returns_ok($got, { type => 'string' }, 'a string');
	covered('IO::read_text/contents');

	my $empty = File::Spec->catfile($dir, 'empty');
	write_atomic($empty, '');
	is(read_text($empty), '', 'an empty file is an empty string, not undef');
	covered('IO::read_text/empty');

	my $missing = File::Spec->catfile($dir, 'missing');
	like(error_of(sub { read_text($missing) }), qr/\ACannot read \Q$missing\E: /, 'io.read');
	covered('IO::read_text/io.read');
};

subtest 'IO::temp_file' => sub {
	my $dir = File::Spec->catdir(tempdir(DIR => $SCRATCH), 'created', 'here');

	my ($pair) = keeps_globals('temp_file', sub { temp_file($dir) });
	returns_ok($pair, { type => 'arrayref', min => 2, max => 2 }, 'a [handle, path] pair');
	my ($fh, $path) = @{$pair};
	ok(-d $dir, 'the directory was created');
	ok(-f $path, 'the file exists');
	is(Cwd::realpath(File::Basename::dirname($path)), Cwd::realpath($dir), 'beside its final location');
	like(basename($path), qr/\A\Q$CONFIG{temp_prefix}\E/, "named $CONFIG{temp_prefix}...");
	SKIP: {
		skip 'no permission bits on Windows', 1 if $^O eq $CONFIG{win32};
		is((stat $path)[2] & $CONFIG{mode_mask}, oct('666') & ~umask, 'mode as an ordinary open would give');
	}
	close $fh;
	my ($fh2, $path2) = @{ temp_file($dir) };
	close $fh2;
	isnt($path2, $path, 'each call makes a new file');
	covered('IO::temp_file/pair');

	SKIP: {
		skip_states('permissions are not enforced here', 4, 'IO::temp_file/io.temp', 'IO::temp_file/io.mkdir') unless $CAN_DENY;
		my $locked = read_only_dir('temp-locked');
		like(error_of(sub { temp_file($locked) }), qr/\ACannot create a temporary file in \Q$locked\E: \S/, 'io.temp');
		covered('IO::temp_file/io.temp');
		my $below = File::Spec->catdir($locked, 'sub');
		like(error_of(sub { temp_file($below) }), qr/\ACannot create directory \Q$below\E: \S/, 'io.mkdir');
		covered('IO::temp_file/io.mkdir');
		chmod $CONFIG{writable}, $locked;
	}
};

subtest 'IO::write_atomic' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	my $path = File::Spec->catfile($dir, 'deep', 'er', 'file');

	my ($got) = keeps_globals('write_atomic', sub { write_atomic($path, 'first') });
	is($got, 1, 'returns 1');
	is(read_text($path), 'first', 'missing parents are created and the data written');
	write_atomic($path, 'second');
	is(read_text($path), 'second', 'an existing file is replaced');
	my $parent = File::Basename::dirname($path);
	is_deeply([ grep { /\A\Q$CONFIG{temp_prefix}\E/ } @{ list_dir($parent) } ], [], 'no temporary file is left');
	covered('IO::write_atomic/1');

	# The target is a non-empty directory, which no rename can replace.
	my $blocked = File::Spec->catdir($dir, 'blocked');
	make_path(File::Spec->catdir($blocked, 'child'));
	like(error_of(sub { write_atomic($blocked, 'x') }), qr/\ACannot move \S+ to \Q$blocked\E: \S/, 'io.rename');
	is_deeply([ grep { /\A\Q$CONFIG{temp_prefix}\E/ } @{ list_dir($dir) } ], [], '... and the temporary file is removed');
	covered('IO::write_atomic/io.rename');

	SKIP: {
		skip_states("no $CONFIG{dev_full}", 2, 'IO::write_atomic/io.write') unless -c $CONFIG{dev_full};
		# A full disk: the temporary file is a handle on /dev/full, whose
		# write fails when the buffer is flushed at close.
		my $temp = File::Spec->catfile($dir, "$CONFIG{temp_prefix}full");
		write_atomic($temp, '');
		my $guard = mock_scoped 'App::FileSync::IO::temp_file' => sub {
			open my $full, '>', $CONFIG{dev_full} or die "open $CONFIG{dev_full}: $!";
			return [ $full, $temp ];
		};
		like(error_of(sub { write_atomic(File::Spec->catfile($dir, 'never'), 'data') }),
			qr/\ACannot write \Q$temp\E: \S/, 'io.write');
		ok(!-e $temp, '... and the temporary file is removed');
		covered('IO::write_atomic/io.write');
	}

	SKIP: {
		skip_states('permissions are not enforced here', 2, 'IO::write_atomic/io.temp') unless $CAN_DENY;
		my $locked = read_only_dir('write-locked');
		my $target = File::Spec->catfile($locked, 'file');
		like(error_of(sub { write_atomic($target, 'x') }), qr/\ACannot create a temporary file in \Q$locked\E: \S/, 'io.temp');
		ok(!-e $target, '... and nothing is written');
		covered('IO::write_atomic/io.temp');
		chmod $CONFIG{writable}, $locked;
	}
};

subtest 'IO::install_file' => sub {
	# The temp file takes the mode and mtime, replaces a file or an empty
	# directory, and is removed if it cannot be moved into place.
	my $dir = tempdir(DIR => $SCRATCH);
	my $make_temp = sub {
		my ($fh, $temp) = @{ temp_file($dir) };
		print {$fh} $_[0];
		close $fh;
		return $temp;
	};

	my $target = File::Spec->catfile($dir, 'target');
	write_atomic($target, 'old');
	my $temp = $make_temp->('new');
	my ($got) = keeps_globals('install_file', sub { install_file($temp, $target, $CONFIG{mtime}, $CONFIG{file_mode}) });
	is($got, $target, 'returns the target');
	returns_ok($got, { type => 'string', min => 1 }, 'a path');
	is(read_text($target), 'new', 'the new contents are in place');
	ok(!-e $temp, 'the temporary file has gone');
	cmp_ok(abs((Time::HiRes::stat($target))[9] - $CONFIG{mtime}), '<', $CONFIG{mtime_slack} + 1, 'the mtime was set');
	SKIP: {
		skip 'no permission bits on Windows', 1 if $^O eq $CONFIG{win32};
		is((stat $target)[2] & $CONFIG{mode_mask}, $CONFIG{file_mode}, 'the mode was set');
	}

	my $empty_dir = File::Spec->catdir($dir, 'was-a-dir');
	make_path($empty_dir);
	install_file($make_temp->('file now'), $empty_dir);
	is(read_text($empty_dir), 'file now', 'an empty directory is replaced');
	covered('IO::install_file/target');

	my $full_dir = File::Spec->catdir($dir, 'full-dir');
	make_path(File::Spec->catdir($full_dir, 'child'));
	is(error_of(sub { install_file($make_temp->('x'), $full_dir) }), "Cannot replace non-empty directory $full_dir", 'io.replace_dir');
	ok(-d File::Spec->catdir($full_dir, 'child'), '... and the directory is untouched');
	covered('IO::install_file/io.replace_dir');

	my $nowhere = File::Spec->catfile($dir, 'no', 'parent');
	my $orphan = $make_temp->('x');
	like(error_of(sub { install_file($orphan, $nowhere) }), qr/\ACannot move \Q$orphan\E to \Q$nowhere\E: \S/, 'io.rename');
	ok(!-e $orphan, '... and the temporary file is removed');
	covered('IO::install_file/io.rename');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'IO::install_file/io.remove') unless $CAN_DENY;
		my $locked = read_only_dir('install-locked');
		chmod $CONFIG{writable}, $locked;
		my $victim = File::Spec->catfile($locked, 'victim');
		write_atomic($victim, 'keep');
		chmod $CONFIG{read_only}, $locked;
		like(error_of(sub { install_file($make_temp->('x'), $victim) }), qr/\ACannot remove \Q$victim\E: \S/, 'io.remove');
		covered('IO::install_file/io.remove');
		chmod $CONFIG{writable}, $locked;
	}
};

subtest 'IO::clear_target' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	my $file = File::Spec->catfile($dir, 'file');
	my $empty = File::Spec->catdir($dir, 'empty');
	write_atomic($file, 'x');
	make_path($empty);

	my ($got) = keeps_globals('clear_target', sub { clear_target($file) });
	is($got, 1, 'returns 1');
	ok(!-e $file, 'a file is removed');
	clear_target($empty);
	ok(!-e $empty, 'an empty directory is removed');
	is(clear_target(File::Spec->catfile($dir, 'absent')), 1, 'nothing there is fine');
	SKIP: {
		skip 'no symlinks', 2 unless eval { symlink('', ''); 1 } && $^O ne $CONFIG{win32};
		my $link = File::Spec->catfile($dir, 'link');
		my $pointee = File::Spec->catdir($dir, 'pointee');
		make_path(File::Spec->catdir($pointee, 'child'));
		symlink $pointee, $link;
		clear_target($link);
		ok(!-l $link, 'a symlink is removed');
		ok(-d File::Spec->catdir($pointee, 'child'), '... not what it points at');
	}
	covered('IO::clear_target/1');

	my $full = File::Spec->catdir($dir, 'full');
	make_path(File::Spec->catdir($full, 'child'));
	is(error_of(sub { clear_target($full) }), "Cannot replace non-empty directory $full", 'io.replace_dir');
	covered('IO::clear_target/io.replace_dir');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'IO::clear_target/io.remove') unless $CAN_DENY;
		my $locked = read_only_dir('clear-locked');
		chmod $CONFIG{writable}, $locked;
		my $victim = File::Spec->catfile($locked, 'victim');
		write_atomic($victim, 'keep');
		chmod $CONFIG{read_only}, $locked;
		like(error_of(sub { clear_target($victim) }), qr/\ACannot remove \Q$victim\E: \S/, 'io.remove');
		covered('IO::clear_target/io.remove');
		chmod $CONFIG{writable}, $locked;
	}
};

subtest 'IO::set_mtime' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	my $path = File::Spec->catfile($dir, 'file');
	write_atomic($path, 'x');

	my ($got) = keeps_globals('set_mtime', sub { set_mtime($path, $CONFIG{mtime}) });
	is($got, 1, 'returns 1');
	cmp_ok(abs((Time::HiRes::stat($path))[9] - $CONFIG{mtime}), '<', $CONFIG{mtime_slack} + 1, 'sub-second mtime set');
	covered('IO::set_mtime/1');

	my $before = (stat $path)[9];
	is(set_mtime($path, undef), 1, 'undef returns 1');
	is((stat $path)[9], $before, '... and leaves the file alone');
	covered('IO::set_mtime/undef_mtime');

	# Where Time::HiRes::utime is unimplemented, whole seconds are stored.
	{
		my $guard = mock_scoped 'Time::HiRes::utime' => sub { die "Time::HiRes::utime(): unimplemented in this platform\n" };
		is(set_mtime($path, $CONFIG{whole_mtime} + 0.7), 1, 'unimplemented: still 1');
	}
	is((stat $path)[9], $CONFIG{whole_mtime}, '... with whole seconds');
	covered('IO::set_mtime/whole_seconds');

	my $missing = File::Spec->catfile($dir, 'missing');
	like(error_of(sub { set_mtime($missing, $CONFIG{mtime}) }), qr/\ACannot set the modification time of \Q$missing\E: \S/, 'io.utime');
	{
		my $guard = mock_scoped 'Time::HiRes::utime' => sub { die "something else broke\n" };
		is(error_of(sub { set_mtime($path, $CONFIG{mtime}) }), "Cannot set the modification time of $path: something else broke",
			'io.utime carries any other failure');
	}
	covered('IO::set_mtime/io.utime');
};

subtest 'IO::sha256_file' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	my $path = File::Spec->catfile($dir, 'file');
	write_atomic($path, "abc\r\n");

	my ($got) = keeps_globals('sha256_file', sub { sha256_file($path) });
	is($got, Digest::SHA::sha256_hex("abc\r\n"), 'the SHA-256 of the bytes');
	returns_ok($got, { type => 'string', matches => $CONFIG{sha_hex} }, 'lower-case hex');
	covered('IO::sha256_file/hex');

	is(sha256_file(File::Spec->catfile($dir, 'missing')), undef, 'a missing file: undef');
	is(sha256_file($dir), undef, 'a directory: undef');
	SKIP: {
		skip 'permissions are not enforced here', 1 unless $CAN_DENY;
		my $secret = File::Spec->catfile($dir, 'secret');
		write_atomic($secret, 'x');
		chmod 0, $secret;
		is(sha256_file($secret), undef, 'an unreadable file: undef');
	}
	covered('IO::sha256_file/undef');
};

subtest 'IO::list_dir' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	write_atomic(File::Spec->catfile($dir, $_), '') for qw(b a .hidden);
	make_path(File::Spec->catdir($dir, 'c'));

	my ($got) = keeps_globals('list_dir', sub { list_dir($dir) });
	is_deeply($got, [ '.hidden', 'a', 'b', 'c' ], 'sorted, without . and ..');
	returns_ok($got, { type => 'arrayref' }, 'an arrayref');
	is_deeply(list_dir(File::Spec->catdir($dir, 'c')), [], 'an empty directory is an empty list');
	covered('IO::list_dir/arrayref');

	$! = 0;
	is(list_dir(File::Spec->catdir($dir, 'missing')), undef, 'a missing directory: undef');
	is($! + 0, ENOENT, '... and $! says why');
	covered('IO::list_dir/undef');
};

subtest 'IO::copy_preserving' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	my $source = File::Spec->catfile($dir, 'source');
	write_atomic($source, 'payload');
	chmod $CONFIG{file_mode}, $source;
	utime $CONFIG{whole_mtime}, $CONFIG{whole_mtime}, $source;
	my $destination = File::Spec->catfile($dir, 'made', 'copy');

	my ($got) = keeps_globals('copy_preserving', sub { copy_preserving($source, $destination) });
	is($got, 1, 'returns 1');
	is(read_text($destination), 'payload', 'the contents, in a new parent directory');
	is((stat $destination)[9], $CONFIG{whole_mtime}, 'the mtime is kept');
	SKIP: {
		skip 'no permission bits on Windows', 1 if $^O eq $CONFIG{win32};
		is((stat $destination)[2] & $CONFIG{mode_mask}, $CONFIG{file_mode}, 'the mode is kept');
	}
	my @stat = stat $source;
	$stat[9] = $CONFIG{whole_mtime} + 1;
	copy_preserving($source, $destination, \@stat);
	is((stat $destination)[9], $CONFIG{whole_mtime} + 1, 'a supplied stat is used');
	covered('IO::copy_preserving/1');

	my $missing = File::Spec->catfile($dir, 'missing');
	like(error_of(sub { copy_preserving($missing, $destination, \@stat) }),
		qr/\ACannot copy \Q$missing\E to \Q$destination\E: \S/, 'io.copy');
	covered('IO::copy_preserving/io.copy');
};

subtest 'IO::append_line' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	my $path = File::Spec->catfile($dir, 'logs', 'journal');

	my ($got) = keeps_globals('append_line', sub { append_line($path, 'one') });
	is($got, 1, 'returns 1');
	append_line($path, 'two');
	is(read_text($path), "one\ntwo\n", 'lines are appended, newline-terminated, in a created directory');
	covered('IO::append_line/1');

	open my $fh, '>>', $path or die "append: $!";
	print {$fh} 'torn';
	close $fh;
	append_line($path, 'three');
	is(read_text($path), "one\ntwo\ntorn\nthree\n", 'a torn last line is ended before the new entry');
	covered('IO::append_line/torn_line');

	SKIP: {
		skip_states("no $CONFIG{dev_full}", 1, 'IO::append_line/io.append') unless -c $CONFIG{dev_full};
		like(error_of(sub { append_line($CONFIG{dev_full}, 'x') }), qr/\ACannot append to \Q$CONFIG{dev_full}\E: \S/, 'io.append');
		covered('IO::append_line/io.append');
	}
};

subtest 'IO::ensure_dir' => sub {
	my $dir = File::Spec->catdir(tempdir(DIR => $SCRATCH), 'a', 'b', 'c');

	my ($got) = keeps_globals('ensure_dir', sub { ensure_dir($dir) });
	is($got, $dir, 'returns the directory');
	ok(-d $dir, 'created with its parents');
	is(ensure_dir($dir), $dir, 'an existing directory is fine');
	returns_ok($got, { type => 'string', min => 1 }, 'a path');
	covered('IO::ensure_dir/directory');

	my $file = File::Spec->catfile($SCRATCH, 'plain-file');
	write_atomic($file, '');
	my $under = File::Spec->catdir($file, 'sub');
	like(error_of(sub { ensure_dir($under) }), qr/\ACannot create directory \Q$under\E: \S/, 'io.mkdir under a file');
	covered('IO::ensure_dir/io.mkdir');
};

# ============================================================================
# App::FileSync
# ============================================================================

subtest 'FileSync::json_encode' => sub {
	my ($got) = keeps_globals('json_encode', sub { json_encode({ b => 1, a => [ 'x' ] }) });
	is($got, '{"a":["x"],"b":1}', 'canonical: keys sorted, one line');
	unlike($got, qr/\n/, 'no trailing newline');
	is(json_encode("caf\xe9"), qq{"caf\xe9"}, 'a byte string travels as its bytes');
	is(json_encode(undef), 'null', 'a bare value is allowed');
	returns_ok($got, { type => 'string', min => 1 }, 'a non-empty string');
	covered('FileSync::json_encode/text');

	my $wide = json_encode([ "\x{263a}", "\xe9" ]);
	is($wide, '["\u263a","\u00e9"]', 'with a wide character, every non-ASCII character is escaped');
	unlike($wide, qr/[^\x00-\x7f]/, '... so the text is ASCII');
	covered('FileSync::json_encode/ascii');

	ok(defined error_of(sub { json_encode(sub { 1 }) }), "a code reference is the backend's error");
	covered('FileSync::json_encode/error');
};

subtest 'FileSync::json_decode' => sub {
	my ($got) = keeps_globals('json_decode', sub { json_decode('{"a":["x",1],"b":null}') });
	is_deeply($got, { a => [ 'x', 1 ], b => undef }, 'the structure');
	is(json_decode('"text"'), 'text', 'a bare value');
	covered('FileSync::json_decode/value');

	my $entry = json_decode('{"p":"caf\u00e9.txt","caf\u00e9":1}');
	is(length($entry->{p}), length("caf\xe9.txt"), 'a value that fits in bytes is bytes');
	ok(!utf8::is_utf8($entry->{p}), '... without the UTF-8 flag');
	my ($key) = grep { $_ ne 'p' } keys %{$entry};
	is($key, "caf\xe9", 'a key is bytes too');
	ok(!utf8::is_utf8($key), '... without the flag');
	is(json_decode('"\u263a"'), "\xe2\x98\xba", 'a wide character comes back as its UTF-8 bytes');
	is_deeply(json_decode(json_encode({ "caf\xe9" => [ "\xff" ] })), { "caf\xe9" => [ "\xff" ] }, 'round trip');
	covered('FileSync::json_decode/bytes');

	ok(defined error_of(sub { json_decode('{bad') }), "malformed JSON is the backend's error");
	covered('FileSync::json_decode/error');
};

subtest 'FileSync::validate_relpath' => sub {
	# One input per documented reason, plus the boundaries the POD gives
	# (4096 bytes in all, 255 per component).
	my $longest = join '/', ('a' x $CONFIG{max_component}) x 15, ('b' x ($CONFIG{max_component} - 1)), 'c';
	is(length $longest, $CONFIG{max_path}, 'the longest allowed path is built');

	my @good = ('a', 'notes/plan.txt', '.profile', 'a/.b/c..d', $longest, 'x' x $CONFIG{max_component}, "caf\xe9");
	for my $path (@good) {
		my @got = keeps_globals('validate_relpath', sub { validate_relpath($path) });
		is_deeply(\@got, [ 1, undef ], 'accepted: ' . substr($path, 0, 40));
	}
	returns_ok([ validate_relpath('a') ], { type => 'arrayref', min => 2, max => 2 }, 'a two-element list');
	covered('FileSync::validate_relpath/ok');

	my %bad = (
		missing            => [ undef, 'missing path' ],
		not_text           => [ [ 'a' ], 'path is not text' ],
		empty              => [ '', 'empty path' ],
		too_long           => [ $longest . 'x', 'path is too long' ],
		absolute           => [ '/etc/passwd', 'absolute path' ],
		drive              => [ 'C:x', 'drive-relative path' ],
		backslash          => [ 'a\\b', 'backslash in path' ],
		nul                => [ "a\0b", 'NUL in path' ],
		control            => [ "a\tb", 'control character in path' ],
		empty_component    => [ 'a//b', 'empty path component' ],
		dot_component      => [ 'a/./b', 'dot path component' ],
		parent_component   => [ 'notes/../secret', 'parent path component' ],
		component_too_long => [ 'a/' . ('b' x ($CONFIG{max_component} + 1)), 'path component is too long' ],
	);
	for my $key (sort keys %bad) {
		my ($path, $reason) = @{ $bad{$key} };
		is_deeply([ validate_relpath($path) ], [ 0, $reason ], "path.$key");
		covered("FileSync::validate_relpath/path.$key");
	}
	is_deeply([ validate_relpath('a/') ], [ 0, 'empty path component' ], 'a trailing slash');
	is_deeply([ validate_relpath("a\x7f") ], [ 0, 'control character in path' ], 'DEL is a control character');
	is_deeply([ validate_relpath('..') ], [ 0, 'parent path component' ], '.. alone');
};

subtest 'FileSync::validate_repo_name and validate_client_id' => sub {
	# The same alphabet and limit for both; the reason names which kind.
	my $longest = 'a' x $CONFIG{max_id};
	for my $id ('docs', 'laptop-1', 'A.b_c-9', $longest, '0') {
		is_deeply([ keeps_globals('validate_repo_name', sub { validate_repo_name($id) }) ], [ 1, undef ], "repo name '$id'");
		is_deeply([ validate_client_id($id) ], [ 1, undef ], "client id '$id'");
	}
	returns_ok([ validate_client_id('a') ], { type => 'arrayref', min => 2, max => 2 }, 'a two-element list');
	covered('FileSync::validate_repo_name/ok', 'FileSync::validate_client_id/ok');

	my %bad = (
		missing  => [ undef, 'missing %s' ],
		not_text => [ {}, '%s is not text' ],
		empty    => [ '', 'empty %s' ],
		too_long => [ $longest . 'a', '%s is too long' ],
		bad      => [ '../etc', "bad %s '../etc'" ],
	);
	for my $key (sort keys %bad) {
		my ($value, $format) = @{ $bad{$key} };
		is_deeply([ validate_repo_name($value) ], [ 0, sprintf($format, 'repo name') ], "repo name: id.$key");
		is_deeply([ validate_client_id($value) ], [ 0, sprintf($format, 'client id') ], "client id: id.$key");
		covered("FileSync::validate_id/id.$key");
	}
	is_deeply([ validate_client_id('-x') ], [ 0, "bad client id '-x'" ], 'must start with a letter or digit');
	is_deeply([ validate_client_id('a b') ], [ 0, "bad client id 'a b'" ], 'no spaces');
	is_deeply([ validate_client_id("a\n") ], [ 0, "bad client id 'a\n'" ], 'no trailing newline');
};

subtest 'FileSync::parse_since and parse_until' => sub {
	# A date is midnight UTC (since) or the day's last second (until); an
	# epoch passes through; undef is undef; anything else is when.bad naming
	# the option.
	my ($since) = keeps_globals('parse_since', sub { parse_since('2026-10-22') });
	is($since, $CONFIG{day_epoch}, 'since: a date is midnight UTC');
	returns_ok($since, { type => 'integer', min => 0 }, 'an epoch');
	covered('FileSync::parse_since/date');
	is(parse_since('123'), 123, 'since: an epoch');
	is(parse_since('0'), 0, 'since: epoch zero');
	covered('FileSync::parse_since/epoch');
	is(parse_since(undef), undef, 'since: undef');
	covered('FileSync::parse_since/undef');
	is(error_of(sub { parse_since('yesterday') }), "Bad --since 'yesterday' (use YYYY-MM-DD or an epoch)", 'since: when.bad');
	is(error_of(sub { parse_since('2026-02-30') }), "Bad --since '2026-02-30' (use YYYY-MM-DD or an epoch)", 'a date that does not exist');
	is(error_of(sub { parse_since('-5', '--from') }), "Bad --from '-5' (use YYYY-MM-DD or an epoch)", 'the option is named');
	covered('FileSync::parse_since/when.bad');

	my ($until) = keeps_globals('parse_until', sub { parse_until('2026-10-22') });
	is($until, $CONFIG{day_last}, 'until: a date is its last second');
	covered('FileSync::parse_until/date');
	is(parse_until('123'), 123, 'until: an epoch is unchanged');
	covered('FileSync::parse_until/epoch');
	is(parse_until(undef), undef, 'until: undef');
	covered('FileSync::parse_until/undef');
	is(error_of(sub { parse_until('22/10/2026') }), "Bad --until '22/10/2026' (use YYYY-MM-DD or an epoch)", 'until: when.bad');
	covered('FileSync::parse_until/when.bad');
};

subtest 'FileSync::format_utc' => sub {
	my ($got) = keeps_globals('format_utc', sub { format_utc(0) });
	is($got, '19700101T000000Z', 'epoch zero');
	is(format_utc($CONFIG{conflict_time}), '20261022T101500Z', 'a later time, in UTC');
	covered('FileSync::format_utc/epoch');

	my $before = time;
	my $now = format_utc();
	my $after = time;
	returns_ok($now, { type => 'string', matches => $CONFIG{utc_stamp} }, 'YYYYMMDDTHHMMSSZ');
	ok($now ge format_utc($before) && $now le format_utc($after), 'no argument: now');
	covered('FileSync::format_utc/now');
};

subtest 'FileSync::split_name' => sub {
	my ($got) = keeps_globals('split_name', sub { split_name('notes/plan.v2.txt') });
	is_deeply($got, [ 'notes', 'plan.v2', '.txt' ], 'directory, stem, last extension');
	is_deeply(split_name('a/b/report'), [ 'a/b', 'report', '' ], 'no extension');
	is_deeply(split_name('.profile'), [ '', '.profile', '' ], 'a leading dot is the stem');
	is_deeply(split_name('dir/.config.json'), [ 'dir', '.config', '.json' ], 'a dotfile with an extension');
	is_deeply(split_name('top.txt'), [ '', 'top', '.txt' ], 'top level: empty directory');
	returns_ok($got, { type => 'arrayref', min => 3, max => 3 }, 'three parts');
	covered('FileSync::split_name/parts');
};

subtest 'FileSync::name_with_suffix' => sub {
	my ($got) = keeps_globals('name_with_suffix', sub { name_with_suffix('a/b.txt', 3) });
	is($got, 'a/b-3.txt', 'numbered before the extension, directory kept');
	is(name_with_suffix('report.txt', 2), 'report-2.txt', 'top level');
	is(name_with_suffix('README', 2), 'README-2', 'no extension');
	is(name_with_suffix('.profile', 2), '.profile-2', 'a dotfile');
	covered('FileSync::name_with_suffix/name');
};

subtest 'FileSync::conflict_name' => sub {
	my ($got) = keeps_globals('conflict_name', sub { conflict_name('report.txt', 'laptop-1', $CONFIG{conflict_time}) });
	is($got, 'report.conflict-laptop-1-20261022T101500Z.txt', 'the POD example');
	is(conflict_name('a/b/notes', 'pc', 0), 'a/b/notes.conflict-pc-19700101T000000Z', 'directory kept, no extension');
	like(conflict_name('x.txt', 'pc'), qr/\Ax\.conflict-pc-\d{8}T\d{6}Z\.txt\z/, 'no time: now');
	covered('FileSync::conflict_name/name');

	is(conflict_name('x.txt', undef, 0), 'x.conflict-unknown-19700101T000000Z.txt', 'no client id: unknown');
	is(conflict_name('x.txt', 'a/b c', 0), 'x.conflict-a_b_c-19700101T000000Z.txt', 'characters outside the id alphabet are flattened');
	is(conflict_name('x.txt', '', 0), 'x.conflict-unknown-19700101T000000Z.txt', 'an empty id: unknown');
	covered('FileSync::conflict_name/unknown_client');

	my $long = conflict_name('dir/' . ('s' x 300) . '.txt', 'pc', 0);
	cmp_ok(length(basename($long)), '<=', $CONFIG{conflict_max}, 'a long stem is trimmed to fit');
	like($long, qr{\Adir/s+\.conflict-pc-19700101T000000Z\.txt\z}, '... keeping the marker and extension');
	covered('FileSync::conflict_name/truncated');

	my $ext = '.' . ('e' x $CONFIG{conflict_max});
	my $odd = conflict_name("stem$ext", 'pc', 0);
	like($odd, qr/\Astem\.e+\.conflict-pc-19700101T000000Z\z/, 'an extension too long to keep: the marker goes at the end');
	cmp_ok(length($odd), '<=', $CONFIG{max_component}, '... within the component limit');
	covered('FileSync::conflict_name/long_extension');
};

# ============================================================================
# App::FileSync::Lock
# ============================================================================

subtest 'Lock::acquire' => sub {
	# flock locks belong to an open file description, so a second open of
	# the same file in this process contends exactly as another process
	# would: that is the documented undef case.
	my $dir = tempdir(DIR => $SCRATCH);
	my $path = File::Spec->catfile($dir, 'locks', 'repo.lock');

	my ($held) = keeps_globals('acquire', sub { App::FileSync::Lock::acquire(path => $path) });
	ok(defined Scalar::Util::openhandle($held), 'a handle holding the lock');
	ok(-f $path, 'the file and its directory were created');
	covered('Lock::acquire/handle');

	is(App::FileSync::Lock::acquire(path => $path, nonblock => 1), undef, 'nonblock while held: undef');
	covered('Lock::acquire/undef');

	close $held;
	my $again = App::FileSync::Lock::acquire(path => $path, nonblock => 1);
	ok(defined $again, 'closing the handle releases the lock');
	close $again;

	is(error_of(sub { App::FileSync::Lock::acquire() }), "Lock::acquire: 'path' is required", 'args.missing');
	covered('Lock::acquire/args.missing');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Lock::acquire/io.append') unless $CAN_DENY;
		my $locked = read_only_dir('lock-locked');
		my $file = File::Spec->catfile($locked, 'x.lock');
		like(error_of(sub { App::FileSync::Lock::acquire(path => $file) }), qr/\ACannot append to \Q$file\E: \S/, 'io.append');
		covered('Lock::acquire/io.append');
		chmod $CONFIG{writable}, $locked;
	}
};

# ============================================================================
# App::FileSync::Ignore
# ============================================================================

subtest 'Ignore::new' => sub {
	my @patterns = ('*.tmp', undef, '', '   ', '# a comment', '#');
	my @copy = @patterns;

	my ($ignore) = keeps_globals('Ignore->new', sub { App::FileSync::Ignore->new(patterns => \@patterns) });
	isa_ok($ignore, 'App::FileSync::Ignore');
	is_deeply(\@patterns, \@copy, "the caller's list is not modified");
	isa_ok(App::FileSync::Ignore->new, 'App::FileSync::Ignore', 'no patterns at all');
	ok(!App::FileSync::Ignore->new->match('anything'), '... which ignores nothing');
	ok(!App::FileSync::Ignore->new(patterns => [ '# x.tmp', '#' ])->match('x.tmp'), 'comments are skipped');
	ok(App::FileSync::Ignore->new(patterns => [ '#draft#' ])->match('#draft#'), 'a hash not followed by a blank is a pattern');
	ok(App::FileSync::Ignore->new(patterns => [ '  x.tmp  ' ])->match('x.tmp'), 'blanks around a pattern are removed');
	covered('Ignore::new/object');

	like(error_of(sub { App::FileSync::Ignore->new(patterns => 'x') }), qr/\AIgnore->new: .*\bpatterns\b/, 'args.invalid');
	covered('Ignore::new/args.invalid');
};

subtest 'Ignore::match' => sub {
	# Each documented rule, in the order the DESCRIPTION gives them.
	my $match = sub {
		my ($patterns, $path, %opt) = @_;
		return App::FileSync::Ignore->new(patterns => $patterns, %opt)->match($path);
	};

	my ($got) = keeps_globals('match', sub { $match->([ '*.tmp' ], 'a.tmp') });
	is($got, 1, '* matches a name');
	is($match->([ '*.tmp' ], 'deep/er/a.tmp'), 1, 'a slash-less pattern matches at any depth');
	is($match->([ 'a?c' ], 'abc'), 1, '? matches one character');
	is($match->([ 'docs/**/*.bak' ], 'docs/x/y/z.bak'), 1, '**/ matches several directories');
	is($match->([ 'docs/**/*.bak' ], 'docs/z.bak'), 1, '... or none');
	is($match->([ 'build/' ], 'src/build'), 1, 'a trailing slash still matches at any depth');
	is($match->([ 'cache' ], 'cache/inner/file'), 1, 'a path inside an ignored directory');
	is($match->([ '*.TMP' ], 'a.tmp', case_insensitive => 1), 1, 'case-insensitive when asked');
	is($match->([ '*', '!keep', 'keep' ], 'keep'), 1, 'later patterns win');
	covered('Ignore::match/1');

	is($match->([ '*.tmp' ], 'a.txt'), 0, 'no match');
	is($match->([ '*.tmp', '!keep.tmp' ], 'keep.tmp'), 0, '! re-includes');
	is($match->([ '/top' ], 'sub/top'), 0, 'a leading slash anchors at the root');
	is($match->([ '/top' ], 'top'), 1, '... and matches there');
	is($match->([ '*.tmp' ], 'dir.tmp/x', ), 1, '(the directory itself matches)');
	is($match->([ 'a*b' ], 'a/b'), 0, '* stays within one component');
	is($match->([ 'a?b' ], 'a/b'), 0, '? does not match a slash');
	is($match->([ '*.TMP' ], 'a.tmp'), 0, 'case-sensitive by default');
	is($match->([ 'a.c' ], 'abc'), 0, 'other characters are literal');
	is($match->([ '*' ], undef), 0, 'undef is never ignored');
	is($match->([ '*' ], ''), 0, 'nor is an empty path');
	covered('Ignore::match/0');
};

# ============================================================================
# App::FileSync::Scan
# ============================================================================

# make_tree($root, %files): write each relative path with its contents.
sub make_tree {
	my ($root, %files) = @_;

	write_atomic(File::Spec->catfile($root, split m{/}, $_), $files{$_}) for keys %files;
	return $root;
}

subtest 'Scan::scan' => sub {
	my $root = make_tree(tempdir(DIR => $SCRATCH), 'a.txt' => 'alpha', 'sub/b.bin' => "\0\1", 'skip/x.tmp' => 'x');
	make_path(File::Spec->catdir($root, 'empty'), File::Spec->catdir($root, 'only-ignored'));
	write_atomic(File::Spec->catfile($root, 'only-ignored', 'y.tmp'), 'y');
	chmod $CONFIG{file_mode}, File::Spec->catfile($root, 'a.txt');
	my $ignore = App::FileSync::Ignore->new(patterns => [ '*.tmp', 'skip' ]);

	my ($scan) = keeps_globals('scan', sub { App::FileSync::Scan::scan(root => $root, ignore => $ignore) });
	returns_ok($scan, {
		type => 'hashref',
		schema => {
			manifest   => { type => 'hashref' },
			stats      => { type => 'hashref' },
			skipped    => { type => 'hashref' },
			unreadable => { type => 'hashref' },
		},
	}, 'the documented shape');
	my $a = $scan->{manifest}{'a.txt'};
	is($a->{t}, 'f', 'a file entry');
	is($a->{s}, 5, '... its size');
	is($a->{h}, Digest::SHA::sha256_hex('alpha'), '... its hash');
	cmp_ok(abs($a->{m} - (Time::HiRes::stat(File::Spec->catfile($root, 'a.txt')))[9]), '<', $CONFIG{mtime_slack}, '... its mtime');
	SKIP: {
		skip 'no permission bits on Windows', 1 if $^O eq $CONFIG{win32};
		is($a->{mode}, $CONFIG{file_mode}, '... and its mode');
	}
	ok($scan->{manifest}{'sub/b.bin'}, 'paths are relative and slash-separated');
	ok(!exists $scan->{manifest}{sub}, 'a directory with files is not an entry');
	is_deeply($scan->{stats}, { files => 2, dirs => 2, bytes => 7, hashed => 2, cached => 0, skipped => 0 }, 'the stats');
	is_deeply($scan->{skipped}, {}, 'nothing skipped');
	is_deeply($scan->{unreadable}, {}, 'nothing unreadable');
	covered('Scan::scan/result');

	is_deeply($scan->{manifest}{empty}, { t => 'd' }, 'an empty directory is an entry');
	is_deeply($scan->{manifest}{'only-ignored'}, { t => 'd' }, 'so is one empty after ignores');
	covered('Scan::scan/empty_dir');

	ok(!exists $scan->{manifest}{'skip/x.tmp'} && !exists $scan->{manifest}{skip}, 'ignored paths are absent');
	covered('Scan::scan/ignored');

	# A cache entry whose size and mtime still match is trusted, hash and all.
	my %cache = %{ $scan->{manifest} };
	$cache{'a.txt'} = { %{$a}, h => 'from-the-cache' };
	my $again = App::FileSync::Scan::scan(root => $root, ignore => $ignore, cache => \%cache);
	is($again->{manifest}{'a.txt'}{h}, 'from-the-cache', 'a matching cache entry is reused');
	is($again->{stats}{cached}, 2, 'counted as cached');
	is($again->{stats}{hashed}, 0, 'nothing rehashed');
	$cache{'a.txt'} = { %{$a}, h => 'from-the-cache', s => 99 };
	is(App::FileSync::Scan::scan(root => $root, ignore => $ignore, cache => \%cache)->{manifest}{'a.txt'}{h},
		Digest::SHA::sha256_hex('alpha'), 'a size mismatch rehashes');
	covered('Scan::scan/cached');

	is(error_of(sub { App::FileSync::Scan::scan() }), "Scan::scan: 'root' is required", 'args.missing');
	covered('Scan::scan/args.missing');
};

subtest 'Scan::scan (skipped entries)' => sub {
	# Each skip reason from the MESSAGES table, provoked for real where the
	# platform allows it.  Skipped entries are reported, never raised.
	my $root = make_tree(tempdir(DIR => $SCRATCH), 'ok.txt' => 'ok', 'gone.txt' => 'x');
	my $denied = $! = 0;

	SKIP: {
		skip_states('no symlinks on Windows', 1, 'Scan::scan/scan.symlink') if $^O eq $CONFIG{win32};
		symlink 'ok.txt', File::Spec->catfile($root, 'link');
		my $scan = App::FileSync::Scan::scan(root => $root);
		is($scan->{skipped}{link}, 'symbolic link', 'scan.symlink');
		covered('Scan::scan/scan.symlink');
		unlink File::Spec->catfile($root, 'link');
	}

	SKIP: {
		require POSIX;
		my $fifo = File::Spec->catfile($root, 'fifo');
		skip_states('no fifos here', 1, 'Scan::scan/scan.special') unless $^O ne $CONFIG{win32} && POSIX::mkfifo($fifo, oct('600'));
		my $scan = App::FileSync::Scan::scan(root => $root);
		is($scan->{skipped}{fifo}, 'not a regular file', 'scan.special');
		ok(!$scan->{unreadable}{fifo}, '... which is not "unreadable"');
		covered('Scan::scan/scan.special');
		unlink $fifo;
	}

	SKIP: {
		skip_states('permissions are not enforced here', 7, 'Scan::scan/scan.unreadable', 'Scan::scan/scan.cannot_list', 'Scan::scan/root_unreadable') unless $CAN_DENY;
		my $secret = File::Spec->catfile($root, 'secret.txt');
		write_atomic($secret, 'x');
		chmod 0, $secret;
		my $closed = File::Spec->catdir($root, 'closed');
		make_path($closed);
		write_atomic(File::Spec->catfile($closed, 'inside'), 'x');
		chmod 0, $closed;

		my $scan = App::FileSync::Scan::scan(root => $root);
		like($scan->{skipped}{'secret.txt'}, qr/\Acannot read: \S/, 'scan.unreadable');
		is($scan->{unreadable}{'secret.txt'}, 1, '... and listed as unreadable');
		covered('Scan::scan/scan.unreadable');
		like($scan->{skipped}{closed}, qr/\Acannot read directory: \S/, 'scan.cannot_list');
		is($scan->{unreadable}{closed}, 1, '... and listed as unreadable');
		ok(!exists $scan->{manifest}{closed}, '... not mistaken for an empty directory');
		covered('Scan::scan/scan.cannot_list');
		chmod $CONFIG{writable}, $closed;
		chmod $CONFIG{file_mode}, $secret;

		my $unlisted = tempdir(DIR => $SCRATCH);
		chmod 0, $unlisted;
		my $none = App::FileSync::Scan::scan(root => $unlisted);
		is($none->{unreadable}{'.'}, 1, "an unlistable root is '.'");
		covered('Scan::scan/root_unreadable');
		chmod $CONFIG{writable}, $unlisted;
	}

	# An entry that vanishes between the listing and the stat cannot be made
	# to happen on demand, so lstat is made to fail for one name.
	my $real = \&Time::HiRes::lstat;
	{
		my $guard = mock_scoped 'Time::HiRes::lstat' => sub {
			if ($_[0] =~ /gone\.txt\z/) { $! = ENOENT; return }
			return $real->($_[0]);
		};
		my $scan = App::FileSync::Scan::scan(root => $root);
		my $enoent = do { local $! = ENOENT; "$!" };
		is($scan->{skipped}{'gone.txt'}, "cannot stat: $enoent", 'scan.cannot_stat');
		is($scan->{unreadable}{'gone.txt'}, 1, '... and listed as unreadable');
		ok($scan->{manifest}{'ok.txt'}, 'the rest of the tree is still scanned');
		is($scan->{stats}{skipped}, 1, 'stats count the skip');
	}
	covered('Scan::scan/scan.cannot_stat');
};

subtest 'Scan::clean_stale_temps' => sub {
	my $root = tempdir(DIR => $SCRATCH);
	my $old = File::Spec->catfile($root, 'deep', "$CONFIG{temp_prefix}old");
	my $young = File::Spec->catfile($root, "$CONFIG{temp_prefix}young");
	my $other = File::Spec->catfile($root, 'old-but-ordinary');
	write_atomic($_, 'x') for $old, $young, $other;
	utime $CONFIG{whole_mtime}, $CONFIG{whole_mtime}, $old, $other;

	my ($removed) = keeps_globals('clean_stale_temps', sub { App::FileSync::Scan::clean_stale_temps(root => $root) });
	is($removed, 1, 'one stale temporary file removed');
	returns_ok($removed, { type => 'integer', min => 0 }, 'a count');
	ok(!-e $old, 'the old one, below the root');
	ok(-e $young, 'a young one may belong to a running sync');
	ok(-e $other, 'an ordinary file is never touched');
	is(App::FileSync::Scan::clean_stale_temps(root => $root, max_age => 0), 1, 'max_age 0 removes the young one too');
	ok(!-e $young, '... it has gone');
	covered('Scan::clean_stale_temps/count');

	is(App::FileSync::Scan::clean_stale_temps(root => File::Spec->catdir($root, 'missing')), 0, 'a missing root: 0');
	is(App::FileSync::Scan::clean_stale_temps(), 0, 'no root: 0');
	covered('Scan::clean_stale_temps/no_root');
};

# ============================================================================
# App::FileSync::Verify
# ============================================================================

subtest 'Verify::verify' => sub {
	# Record a tree, then change it in each documented way.
	my $root = make_tree(tempdir(DIR => $SCRATCH), 'a.txt' => 'alpha', 'b.txt' => 'bravo', 'c.txt' => 'charlie');
	make_path(File::Spec->catdir($root, 'dir'));
	my $record = App::FileSync::Scan::scan(root => $root)->{manifest};
	my $verify = sub { App::FileSync::Verify::verify(root => $root, entries => $record, @_) };

	my ($clean) = keeps_globals('verify', sub { $verify->() });
	returns_ok($clean, {
		type => 'hashref',
		schema => {
			root     => { type => 'string', min => 1 },
			ok       => { type => 'integer', min => 0, max => 1 },
			modified => { type => 'arrayref' },
			missing  => { type => 'arrayref' },
			extra    => { type => 'arrayref' },
			deep     => { type => 'integer', min => 0, max => 1 },
			files    => { type => 'integer', min => 0 },
			known    => { type => 'integer', min => 0 },
			rehashed => { type => 'integer', min => 0 },
			trusted  => { type => 'integer', min => 0 },
			sampled  => { type => 'integer', min => 0 },
		},
	}, 'the documented shape');
	is($clean->{ok}, 1, 'an unchanged tree is ok');
	is($clean->{root}, $root, 'root is reported');
	is($clean->{files}, 3, 'files found');
	is($clean->{known}, 4, 'entries in the record');
	is($clean->{trusted}, 3, 'unchanged-looking files are trusted');
	is($clean->{rehashed}, 0, '... not rehashed');
	is($clean->{deep}, 0, 'not deep');
	is($clean->{sampled}, 0, 'nothing sampled');
	covered('Verify::verify/ok');

	# Same size and mtime, different bytes: only rehashing can see it.
	my $b_path = File::Spec->catfile($root, 'b.txt');
	my $mtime = (Time::HiRes::stat($b_path))[9];
	write_atomic($b_path, 'BRAVO');
	set_mtime($b_path, $mtime);
	is($verify->()->{ok}, 1, 'a shallow verify trusts size and mtime');

	my $deep = $verify->(deep => 1);
	is($deep->{ok}, 0, 'deep finds the change');
	is($deep->{deep}, 1, 'deep is reported');
	is($deep->{rehashed}, 3, 'every file rehashed');
	is_deeply($deep->{modified}, [ { p => 'b.txt', expected => Digest::SHA::sha256_hex('bravo'), got => Digest::SHA::sha256_hex('BRAVO') } ],
		'modified: path, expected and got');
	covered('Verify::verify/deep');

	my %only_b = ('b.txt' => $record->{'b.txt'});
	my $sampled = App::FileSync::Verify::verify(root => $root, entries => \%only_b, sample => 1);
	is($sampled->{sampled}, 1, 'one file sampled');
	is_deeply($sampled->{modified}, [ { p => 'b.txt', expected => Digest::SHA::sha256_hex('bravo'), got => Digest::SHA::sha256_hex('BRAVO'), sampled => 1 } ],
		'a sampled change is marked as such');
	covered('Verify::verify/sampled');

	write_atomic(File::Spec->catfile($root, 'a.txt'), 'changed size');
	is_deeply($verify->()->{modified}[0]{p}, 'a.txt', 'a size change is rehashed and reported shallowly');
	covered('Verify::verify/modified');

	rmdir File::Spec->catdir($root, 'dir');
	write_atomic(File::Spec->catfile($root, 'dir'), 'now a file');
	unlink File::Spec->catfile($root, 'c.txt');
	write_atomic(File::Spec->catfile($root, 'z-new.txt'), 'new');
	write_atomic(File::Spec->catfile($root, 'y.tmp'), 'ignored');
	my $changed = $verify->(ignore => App::FileSync::Ignore->new(patterns => [ '*.tmp' ]));
	is($changed->{ok}, 0, 'not ok');
	is_deeply([ grep { $_->{p} eq 'dir' } @{ $changed->{modified} } ], [ { p => 'dir', reason => 'type changed' } ], 'verify.type_changed');
	covered('Verify::verify/verify.type_changed');
	is_deeply($changed->{missing}, [ { p => 'c.txt', t => 'f' } ], 'missing: path and type');
	covered('Verify::verify/missing');
	is_deeply($changed->{extra}, [ { p => 'z-new.txt', t => 'f' } ], 'extra: path and type, ignored paths left out');
	covered('Verify::verify/extra');
	is_deeply([ map { $_->{p} } @{ $changed->{modified} } ], [ sort map { $_->{p} } @{ $changed->{modified} } ], 'sorted by path');

	my $file = File::Spec->catfile($root, 'a.txt');
	is(error_of(sub { App::FileSync::Verify::verify(root => $file) }), "Verify: $file is not a directory", 'verify.no_root');
	covered('Verify::verify/verify.no_root');
};

# ============================================================================
# App::FileSync::Merge
# ============================================================================

subtest 'Merge::plan (client)' => sub {
	# One path per row of the FORMAL SPECIFICATION table.  B, A and M are
	# the base, client and master entries.
	my $f = sub { { t => 'f', h => $_[0], s => 1, m => $_[1] // 0 } };
	my $d = { t => 'd' };
	my %base = (
		gone       => $f->('g'),
		del_remote => $f->('r'),
		del_local  => $f->('l'),
		pulled     => $f->('p'),
		pushed     => $f->('u'),
		same       => $f->('s'),
		restore_m  => $f->('rm'),
		restore_c  => $f->('rc'),
		clash      => $f->('c'),
	);
	my %client = (
		del_local  => $f->('l'),
		pulled     => $f->('p'),
		pushed     => $f->('u2'),
		same       => $f->('s2'),
		restore_c  => $f->('rc2'),
		clash      => $f->('c-client', 100),
		new_client => $f->('n'),
	);
	my %master = (
		del_remote => $f->('r'),
		pulled     => $f->('p2'),
		pushed     => $f->('u'),
		same       => $f->('s2'),
		restore_m  => $f->('rm2'),
		clash      => $f->('c-master', 200),
		new_master => $f->('nm'),
	);

	my ($plan) = keeps_globals('plan', sub {
		App::FileSync::Merge::plan(base => \%base, client => \%client, master => \%master, client_id => 'laptop', now => 0);
	});
	returns_ok($plan, {
		type => 'hashref',
		schema => {
			actions   => { type => 'arrayref' },
			warnings  => { type => 'arrayref' },
			deletions => { type => 'integer', min => 0 },
			conflicts => { type => 'integer', min => 0 },
		},
	}, 'the documented shape');
	my %by_path = map { $_->{p} => $_ } @{ $plan->{actions} };
	verbose(explain($plan)) if $ENV{TEST_VERBOSE};

	ok(!exists $by_path{gone}, 'gone on both sides: nothing');
	ok(!exists $by_path{same}, 'already converged: nothing');
	covered('Merge::plan/no_action');

	is_deeply($by_path{del_remote}, { a => 'delete_remote', p => 'del_remote' }, 'deleted on the client, unchanged on the master');
	covered('Merge::plan/delete_remote');
	is_deeply($by_path{del_local}, { a => 'delete_local', p => 'del_local', t => 'f' }, 'deleted on the master, unchanged on the client');
	covered('Merge::plan/delete_local');

	is_deeply($by_path{pulled}, { a => 'pull', p => 'pulled', t => 'f', h => 'p2' }, 'changed on the master only: pull');
	is_deeply($by_path{new_master}, { a => 'pull', p => 'new_master', t => 'f', h => 'nm' }, 'new on the master: pull');
	covered('Merge::plan/pull');
	is_deeply($by_path{pushed}, { a => 'push', p => 'pushed', t => 'f', h => 'u2' }, 'changed on the client only: push');
	is_deeply($by_path{new_client}, { a => 'push', p => 'new_client', t => 'f', h => 'n' }, 'new on the client: push');
	covered('Merge::plan/push');

	is_deeply($by_path{restore_m}, { a => 'pull', p => 'restore_m', t => 'f', h => 'rm2' }, 'deleted here, changed there: the master copy comes back');
	is_deeply($by_path{restore_c}, { a => 'push', p => 'restore_c', t => 'f', h => 'rc2' }, 'changed here, deleted there: the client copy goes back');

	is_deeply($by_path{clash}, {
		a => 'conflict', p => 'clash', winner => 'remote', winner_type => 'f', h => 'c-master',
		loser_type => 'f', loser_name => 'clash.conflict-laptop-19700101T000000Z',
	}, 'changed on both: a conflict the newer master wins');
	is($plan->{conflicts}, 1, 'conflicts counted');
	covered('Merge::plan/conflict');

	my @warnings = sort @{ $plan->{warnings} };
	is_deeply(\@warnings, [
		'clash: changed on both laptop and the master; master version kept, laptop version saved as clash.conflict-laptop-19700101T000000Z',
		'restore_c: changed on laptop but deleted on the master; restored to the master',
		'restore_m: deleted on laptop but changed on the master; restored from the master',
	], 'one translated warning per undone change and conflict');
	covered('Merge::plan/merge.conflict_copy', 'Merge::plan/merge.changed_deleted', 'Merge::plan/merge.deleted_changed');

	my @verbs = map { $_->{a} } @{ $plan->{actions} };
	my $first_transfer = (grep { $verbs[$_] !~ /\Adelete_/ } 0 .. $#verbs)[0];
	ok(!grep({ /\Adelete_/ } @verbs[ $first_transfer .. $#verbs ]), 'deletions come before transfers');
	is($plan->{deletions}, 2, 'deletions counted');
	covered('Merge::plan/ordered');
};

subtest 'Merge::plan (conflict winners)' => sub {
	# A file beats an empty directory; the client wins only when it is more
	# than the 2-second tolerance newer; the master wins a tie.
	my $conflict = sub {
		my ($client, $master) = @_;
		my $plan = App::FileSync::Merge::plan(base => { p => { t => 'f', h => 'base' } },
			client => { p => $client }, master => { p => $master }, client_id => 'pc', now => 0);
		return ($plan->{actions}[0], $plan->{warnings}[0]);
	};

	my ($newer) = $conflict->({ t => 'f', h => 'c', m => 103 }, { t => 'f', h => 'm', m => 100 });
	is($newer->{winner}, 'client', 'the client wins when more than 2 seconds newer');
	is($newer->{h}, 'c', "... carrying the client's hash");
	my ($close) = $conflict->({ t => 'f', h => 'c', m => 102 }, { t => 'f', h => 'm', m => 100 });
	is($close->{winner}, 'remote', 'within the tolerance the master wins');

	my ($dir_lost, $warning) = $conflict->({ t => 'd' }, { t => 'f', h => 'm' });
	is($dir_lost->{winner}, 'remote', 'a master file beats a client directory');
	is($dir_lost->{loser_type}, 'd', 'the loser is the directory');
	ok(!exists $dir_lost->{loser_name}, 'a lost directory gets no conflict copy');
	is($warning, 'p: changed on both pc and the master; master version kept, the empty directory on the other side was discarded',
		'merge.conflict_dir');
	covered('Merge::plan/merge.conflict_dir');

	my ($file_wins, $client_kept) = $conflict->({ t => 'f', h => 'c', m => 0 }, { t => 'd' });
	is($file_wins->{winner}, 'client', 'a client file beats a master directory');
	is($file_wins->{winner_type}, 'f', 'winner_type');
	like($client_kept, qr/\Ap: changed on both pc and the master; pc version kept, the empty directory/, '... as the warning says');

	my $plan = App::FileSync::Merge::plan(client => { a => { t => 'f', h => 'x' } }, master => { a => { t => 'f', h => 'y' } }, now => 0);
	is($plan->{actions}[0]{loser_name}, 'a.conflict-unknown-19700101T000000Z', 'client_id defaults to unknown');
	is_deeply(App::FileSync::Merge::plan(), { actions => [], warnings => [], deletions => 0, conflicts => 0 }, 'no manifests: an empty plan');
};

subtest 'Merge::plan (replica)' => sub {
	# A replica mirrors the master: pulls and local deletions only, with a
	# warning for each local change it undoes.
	my $plan = App::FileSync::Merge::plan(
		role   => 'replica',
		base   => { edited => { t => 'f', h => 'e' } },
		client => { edited => { t => 'f', h => 'e2' }, extra => { t => 'f', h => 'x' }, same => { t => 'f', h => 's' } },
		master => { edited => { t => 'f', h => 'e' }, same => { t => 'f', h => 's' }, fresh => { t => 'd' } },
	);
	is_deeply($plan->{actions}, [
		{ a => 'delete_local', p => 'extra', t => 'f' },
		{ a => 'pull', p => 'edited', t => 'f', h => 'e' },
		{ a => 'pull', p => 'fresh', t => 'd' },
	], 'pull what differs, delete what the master lacks, deletions first');
	ok(!grep({ $_->{a} =~ /push|delete_remote|conflict/ } @{ $plan->{actions} }), 'a replica never pushes');
	covered('Merge::plan/replica');
	is_deeply($plan->{warnings}, [
		'edited: changed on the replica; overwritten from the master',
		'extra: removed on the replica; not in the master',
	], 'the undone changes are reported');
	covered('Merge::plan/merge.replica_overwritten', 'Merge::plan/merge.replica_removed');
	is($plan->{deletions}, 1, 'deletions counted');

	like(error_of(sub { App::FileSync::Merge::plan(role => 'mirror') }), qr/\AMerge::plan: 'role' must be one of client, replica, not 'mirror'\z/,
		'an unknown role is refused');
};

subtest 'Merge::check_delete_limit' => sub {
	# Both limits are inclusive; the percentage rounds down but allows at
	# least one; zero disables a limit; force and an empty plan always pass.
	my $check = sub { App::FileSync::Merge::check_delete_limit(@_) };

	my ($got) = keeps_globals('check_delete_limit', sub { $check->(deletions => 0, base_size => 0) });
	is($got, undef, 'deleting nothing is always acceptable');
	is($check->(deletions => 5, base_size => 1000, max_deletes => 5), undef, 'exactly the absolute limit');
	is($check->(deletions => 2, base_size => 25), undef, '10% of 25 allows 2');
	is($check->(deletions => 1, base_size => 5), undef, 'a small repo still allows one');
	is($check->(deletions => 500, base_size => 501, max_deletes => 0, max_delete_percent => 0), undef, 'both limits disabled');
	is($check->(deletions => 500, base_size => 10, force => 1), undef, 'force');
	is($check->(deletions => 50, base_size => 0), undef, 'no known files: the percentage does not apply');
	is($check->(deletions => 200, base_size => 2000), undef, 'the default absolute limit is 200');
	covered('Merge::check_delete_limit/undef');

	is($check->(deletions => 6, base_size => 1000, max_deletes => 5),
		'refusing to delete 6 files (limit is 5); rerun with --force if this is intended', 'merge.too_many at limit + 1');
	is($check->(deletions => 201, base_size => 100_000),
		'refusing to delete 201 files (limit is 200); rerun with --force if this is intended', 'the default absolute limit');
	covered('Merge::check_delete_limit/merge.too_many');

	is($check->(deletions => 3, base_size => 25),
		'refusing to delete 3 of 25 known files (limit is 10%); rerun with --force if this is intended', 'merge.too_many_percent');
	is($check->(deletions => 2, base_size => 5),
		'refusing to delete 2 of 5 known files (limit is 10%); rerun with --force if this is intended', 'a small repo allows only one');
	is($check->(deletions => 51, base_size => 100, max_delete_percent => 50),
		'refusing to delete 51 of 100 known files (limit is 50%); rerun with --force if this is intended', 'a chosen percentage');
	covered('Merge::check_delete_limit/merge.too_many_percent');

	is(error_of(sub { $check->(max_delete_percent => 150) }),
		"Merge::check_delete_limit: 'max_delete_percent' must be no more than 100, not 150", 'a percentage above 100 is refused');
};

# ============================================================================
# App::FileSync::Delta
# ============================================================================

Readonly my %DELTA => (
	block     => 16_384,
	max_block => 1024 * 1024,
	kib       => 1024,
	min_size  => 65_536,
	records   => 4096,
	strong    => 32,
	record    => 36,
	big_file  => 128 * 1024 * 1024,
	huge_file => 100 * 1024 * 1024 * 1024,
	piece     => 65_536,
);

# random_bytes($length): incompressible, reproducible content.
# Built a piece at a time: one map over the whole length makes a list of
# $length scalars, about 600 MB for the 8 MiB chunk, which got the install
# OOM-killed on small machines.  The bytes are the same either way.
sub random_bytes {
	my ($length) = @_;

	srand($length);
	my $bytes = '';
	while ((my $left = $length - length $bytes) > 0) {
		$bytes .= pack 'C*', map { int rand 256 } 1 .. ($left < $DELTA{piece} ? $left : $DELTA{piece});
	}
	return $bytes;
}

# full_handle(): a handle whose every write fails, as on a full disk.
# The handles are kept until the end of the run, where they are freed with
# warnings silenced: freeing one with unwritable bytes buffered warns.
my @FULL_HANDLES;
sub full_handle {
	open my $fh, '>', $CONFIG{dev_full} or die "open $CONFIG{dev_full}: $!";
	$fh->autoflush(1);
	push @FULL_HANDLES, $fh;
	return $fh;
}

subtest 'Delta::block_size' => sub {
	my ($got) = keeps_globals('block_size', sub { App::FileSync::Delta::block_size(0) });
	is($got, $DELTA{block}, 'a small file: 16 KiB');
	is(App::FileSync::Delta::block_size(), $DELTA{block}, 'no size: 16 KiB');
	is(App::FileSync::Delta::block_size($DELTA{block} * $DELTA{records}), $DELTA{block}, 'up to 16 KiB * 4096');
	covered('Delta::block_size/default');

	my $larger = App::FileSync::Delta::block_size($DELTA{big_file});
	cmp_ok($larger, '>', $DELTA{block}, 'a big file: a larger block');
	is($larger % $DELTA{kib}, 0, '... of whole KiB');
	cmp_ok(int($DELTA{big_file} / $larger), '<=', $DELTA{records}, '... keeping the signature within 4096 records');
	returns_ok($larger, { type => 'integer', min => 1024 }, 'an integer of at least 1 KiB');
	covered('Delta::block_size/larger');

	is(App::FileSync::Delta::block_size($DELTA{huge_file}), $DELTA{max_block}, 'never more than 1 MiB');
	covered('Delta::block_size/capped');
};

subtest 'Delta::signature' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	my $path = File::Spec->catfile($dir, 'old');
	my $data = random_bytes($DELTA{block} * 5 + 100);
	write_atomic($path, $data);

	my ($sig) = keeps_globals('signature', sub { App::FileSync::Delta::signature($path) });
	returns_ok($sig, { type => 'hashref' }, 'a hashref');
	is($sig->{size}, length $data, 'size');
	is($sig->{blocklen}, $DELTA{block}, 'the default block length');
	is(scalar @{ $sig->{blocks} }, 5, 'one pair per full block; the short tail is left out');
	is($sig->{blocks}[1][1], Digest::SHA::sha256(substr($data, $DELTA{block}, $DELTA{block})), 'the strong sum is the SHA-256 of the block');
	like($sig->{blocks}[0][0], qr/\A\d+\z/, 'the weak sum is an integer');
	is(scalar @{ App::FileSync::Delta::signature($path, $DELTA{block} * 2)->{blocks} }, 2, 'a chosen block length');
	{
		local $App::FileSync::Delta::MAX_OFFSET = $DELTA{block} * 3;
		is(scalar @{ App::FileSync::Delta::signature($path)->{blocks} }, 3, 'only blocks starting before MAX_OFFSET');
	}
	covered('Delta::signature/signature');

	my $small = File::Spec->catfile($dir, 'small');
	write_atomic($small, 'x' x ($DELTA{min_size} - 1));
	is(App::FileSync::Delta::signature($small), undef, 'smaller than MIN_SIZE: undef');
	is(App::FileSync::Delta::signature(File::Spec->catfile($dir, 'missing')), undef, 'a missing file: undef');
	is(App::FileSync::Delta::signature(undef), undef, 'no path: undef');
	covered('Delta::signature/undef');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Delta::signature/io.read') unless $CAN_DENY;
		my $secret = File::Spec->catfile($dir, 'secret');
		write_atomic($secret, $data);
		chmod 0, $secret;
		like(error_of(sub { App::FileSync::Delta::signature($secret) }), qr/\ACannot read \Q$secret\E: \S/, 'io.read');
		covered('Delta::signature/io.read');
	}
};

subtest 'Delta::encode_signature and decode_signature' => sub {
	my $sig = { blocks => [ [ 1, 'a' x $DELTA{strong} ], [ 0xfffffffe, 'b' x $DELTA{strong} ] ] };

	my ($bytes) = keeps_globals('encode_signature', sub { App::FileSync::Delta::encode_signature($sig) });
	is(length $bytes, 2 * $DELTA{record}, '36 bytes per block');
	is(substr($bytes, 0, 4), pack('N', 1), 'a big-endian weak sum first');
	is(App::FileSync::Delta::encode_signature({}), '', 'no blocks: no bytes');
	covered('Delta::encode_signature/bytes');

	my ($blocks) = keeps_globals('decode_signature', sub { App::FileSync::Delta::decode_signature($bytes, 2) });
	is_deeply($blocks, $sig->{blocks}, 'decoding returns the pairs');
	returns_ok($blocks, { type => 'arrayref' }, 'an arrayref');
	is_deeply(App::FileSync::Delta::decode_signature('', 0), [], 'zero blocks');
	is_deeply(App::FileSync::Delta::decode_signature(undef, undef), [], 'nothing at all is zero blocks');
	covered('Delta::decode_signature/blocks');

	is(error_of(sub { App::FileSync::Delta::decode_signature($bytes, 'two') }), 'Bad signature block count', 'delta.bad_count');
	is(error_of(sub { App::FileSync::Delta::decode_signature($bytes, -1) }), 'Bad signature block count', 'a negative count');
	covered('Delta::decode_signature/delta.bad_count');
	is(error_of(sub { App::FileSync::Delta::decode_signature('abc', 1) }), 'Signature is 3 bytes, expected 36', 'delta.bad_length');
	covered('Delta::decode_signature/delta.bad_length');
};

subtest 'Delta::diff and apply' => sub {
	# Round trips: the delta rebuilds the new file from the old one, and its
	# statistics account for every byte.
	my $dir = tempdir(DIR => $SCRATCH);
	my $old = File::Spec->catfile($dir, 'old');
	my $new = File::Spec->catfile($dir, 'new');
	my $old_data = random_bytes($DELTA{block} * 8);
	my $new_data = $old_data;
	substr($new_data, $DELTA{block} * 3 + 10, 5, 'EDIT!');
	$new_data .= 'appended tail';
	write_atomic($old, $old_data);
	write_atomic($new, $new_data);
	my $sig = App::FileSync::Delta::signature($old);

	my $delta = '';
	open my $out, '>', \$delta or die "in-memory handle: $!";
	my ($stats) = keeps_globals('diff', sub { App::FileSync::Delta::diff($new, $sig, $out) });
	close $out;
	returns_ok($stats, {
		type => 'hashref',
		schema => {
			literal => { type => 'integer', min => 0 },
			copy    => { type => 'integer', min => 0 },
			ops     => { type => 'integer', min => 0 },
		},
	}, 'literal, copy and ops');
	is($stats->{literal} + $stats->{copy}, length $new_data, 'every byte is copied or literal');
	is($stats->{copy}, $DELTA{block} * 7, 'the seven unchanged blocks are copied');
	cmp_ok($stats->{ops}, '>=', 3, 'copy, literal, copy... records');
	covered('Delta::diff/stats');

	open my $in, '<', \$delta or die "in-memory handle: $!";
	my $rebuilt = '';
	open my $result, '>', \$rebuilt or die "in-memory handle: $!";
	my ($applied) = keeps_globals('apply', sub { App::FileSync::Delta::apply($old, $in, $result) });
	close $result;
	is($rebuilt, $new_data, 'apply rebuilds the new file');
	is_deeply($applied, { size => length $new_data }, 'and reports its size');
	returns_ok($applied, { type => 'hashref', schema => { size => { type => 'integer', min => 0 } } }, 'the documented shape');
	covered('Delta::apply/size');

	my $same = '';
	open my $same_out, '>', \$same or die "in-memory handle: $!";
	my $unchanged = App::FileSync::Delta::diff($old, $sig, $same_out);
	is_deeply($unchanged, { literal => 0, copy => length $old_data, ops => 8 }, 'an unchanged file is all copies');

	my $none = '';
	open my $none_out, '>', \$none or die "in-memory handle: $!";
	my $fresh = App::FileSync::Delta::diff($new, { blocklen => $DELTA{block}, blocks => [] }, $none_out);
	is($fresh->{literal}, length $new_data, 'with no blocks everything is literal');

	is(error_of(sub { App::FileSync::Delta::diff($new, $sig, undef) }), 'Delta: no output handle', 'delta.no_output');
	covered('Delta::diff/delta.no_output');
	is(error_of(sub { App::FileSync::Delta::diff($new, { blocks => [] }, \*STDOUT) }), 'Delta: signature has no block length', 'delta.no_block');
	covered('Delta::diff/delta.no_block');
	is(error_of(sub { App::FileSync::Delta::diff($new, { blocklen => '1e3' }, \*STDOUT) }), "Delta: bad block length '1e3'", 'delta.bad_block');
	is(error_of(sub { App::FileSync::Delta::diff($new, { blocklen => -5 }, \*STDOUT) }), "Delta: bad block length '-5'", 'a negative block length');
	covered('Delta::diff/delta.bad_block');
	my $missing = File::Spec->catfile($dir, 'missing');
	like(error_of(sub { App::FileSync::Delta::diff($missing, $sig, \*STDOUT) }), qr/\ACannot read \Q$missing\E: \S/, 'io.read');
	covered('Delta::diff/io.read');

	SKIP: {
		skip_states("no $CONFIG{dev_full}", 2, 'Delta::diff/delta.write', 'Delta::apply/delta.write_restored') unless -c $CONFIG{dev_full};
		like(error_of(sub { App::FileSync::Delta::diff($new, $sig, full_handle()) }), qr/\ACannot write the delta: \S/, 'delta.write');
		covered('Delta::diff/delta.write');
		open my $replay, '<', \$delta or die "in-memory handle: $!";
		like(error_of(sub { App::FileSync::Delta::apply($old, $replay, full_handle()) }), qr/\ACannot write the restored file: \S/,
			'delta.write_restored');
		covered('Delta::apply/delta.write_restored');
	}

	my $outside = '';
	open my $bad_out, '>', \$outside or die "in-memory handle: $!";
	App::FileSync::Delta::write_copy($bad_out, length($old_data) - 1, 10);
	close $bad_out;
	open my $bad_in, '<', \$outside or die "in-memory handle: $!";
	is(error_of(sub { App::FileSync::Delta::apply($old, $bad_in, \*STDOUT) }), "Unexpected end of $old", 'a copy past the old file: io.short');
	covered('Delta::apply/io.short');

	open my $any, '<', \$delta or die "in-memory handle: $!";
	like(error_of(sub { App::FileSync::Delta::apply($missing, $any, \*STDOUT) }), qr/\ACannot read \Q$missing\E: \S/, 'apply: io.read');
	covered('Delta::apply/io.read');

	SKIP: {
		skip_states('no /dev/fd', 1, 'Delta::apply/io.seek') unless -d '/dev/fd' && $^O ne $CONFIG{win32};
		# The old "file" is a pipe, which cannot seek.
		pipe(my $reader, my $writer) or die "pipe: $!";
		print {$writer} 'abc';
		close $writer;
		my $pipe = '/dev/fd/' . fileno($reader);
		# FreeBSD without fdescfs mounted has a /dev/fd holding only 0, 1 and 2.
		skip_states("no $pipe", 1, 'Delta::apply/io.seek') unless -e $pipe;
		open my $copy_in, '<', \$delta or die "in-memory handle: $!";
		like(error_of(sub { App::FileSync::Delta::apply($pipe, $copy_in, \*STDOUT) }), qr/\ACannot seek in \Q$pipe\E: \S/, 'io.seek');
		covered('Delta::apply/io.seek');
	}
};

subtest 'Delta::write_copy, write_literal and read_op' => sub {
	# Records written by one side are read back unchanged by the other.
	my $spool = '';
	open my $out, '>', \$spool or die "in-memory handle: $!";
	my ($copied) = keeps_globals('write_copy', sub { App::FileSync::Delta::write_copy($out, 7, 9) });
	is($copied, 1, 'write_copy returns 1');
	covered('Delta::write_copy/1');
	my ($literal) = keeps_globals('write_literal', sub { App::FileSync::Delta::write_literal($out, "bytes\0") });
	is($literal, 1, 'write_literal returns 1');
	covered('Delta::write_literal/1');
	my $length = length $spool;
	is(App::FileSync::Delta::write_literal($out, ''), 1, 'an empty literal returns 1');
	is(App::FileSync::Delta::write_literal($out, undef), 1, '... as does undef');
	is(length $spool, $length, '... and writes nothing');
	covered('Delta::write_literal/empty');
	close $out;

	open my $in, '<', \$spool or die "in-memory handle: $!";
	is_deeply([ keeps_globals('read_op', sub { App::FileSync::Delta::read_op($in) }) ], [ 'copy', 7, 9 ], 'a copy record');
	covered('Delta::read_op/copy');
	is_deeply([ App::FileSync::Delta::read_op($in) ], [ 'literal', "bytes\0" ], 'a literal record');
	is_deeply([ App::FileSync::Delta::read_op(do { open my $z, '<', \"L\0\0\0\0" or die; $z }) ], [ 'literal', '' ], 'an empty literal record');
	covered('Delta::read_op/literal');
	is_deeply([ App::FileSync::Delta::read_op($in) ], [], 'the end: an empty list');
	covered('Delta::read_op/end');

	my $junk = 'X';
	open my $bad, '<', \$junk or die "in-memory handle: $!";
	is(error_of(sub { App::FileSync::Delta::read_op($bad) }), "Bad delta record 'X'", 'delta.bad_record');
	covered('Delta::read_op/delta.bad_record');

	my $torn = "C\0\0";
	open my $short, '<', \$torn or die "in-memory handle: $!";
	is(error_of(sub { App::FileSync::Delta::read_op($short) }), 'Unexpected end of delta', 'io.short');
	covered('Delta::read_op/io.short');

	my $dir = tempdir(DIR => $SCRATCH);
	my $file = File::Spec->catfile($dir, 'write-only');
	open my $write_only, '>', $file or die "open: $!";
	{
		local $SIG{__WARN__} = sub { };
		like(error_of(sub { App::FileSync::Delta::read_op($write_only) }), qr/\ACannot read the delta: \S/, 'delta.read');
	}
	covered('Delta::read_op/delta.read');
	close $write_only;

	SKIP: {
		skip_states("no $CONFIG{dev_full}", 1, 'Delta::write_literal/delta.write') unless -c $CONFIG{dev_full};
		like(error_of(sub { App::FileSync::Delta::write_literal(full_handle(), 'x') }), qr/\ACannot write the delta: \S/, 'delta.write');
		like(error_of(sub { App::FileSync::Delta::write_copy(full_handle(), 0, 1) }), qr/\ACannot write the delta: \S/, '... for a copy too');
		covered('Delta::write_literal/delta.write');
	}
};

subtest 'Delta::read_exact' => sub {
	my $data = 'abcdef';
	open my $in, '<', \$data or die "in-memory handle: $!";

	my ($got) = keeps_globals('read_exact', sub { App::FileSync::Delta::read_exact($in, 4, 'thing') });
	is($got, 'abcd', 'exactly the bytes asked for');
	is(App::FileSync::Delta::read_exact($in, 0, 'thing'), '', 'zero bytes');
	returns_ok($got, { type => 'string' }, 'a string');
	covered('Delta::read_exact/bytes');

	is(error_of(sub { App::FileSync::Delta::read_exact($in, 3, 'thing') }), 'Unexpected end of thing', 'io.short names what');
	covered('Delta::read_exact/io.short');

	my $file = File::Spec->catfile(tempdir(DIR => $SCRATCH), 'write-only');
	open my $write_only, '>', $file or die "open: $!";
	{
		local $SIG{__WARN__} = sub { };
		like(error_of(sub { App::FileSync::Delta::read_exact($write_only, 1, 'thing') }), qr/\ACannot read thing: \S/, 'io.read');
	}
	covered('Delta::read_exact/io.read');
	close $write_only;
};

# ============================================================================
# App::FileSync::Config
# ============================================================================

# The environment variables Config and Settings read, cleared for a subtest.
Readonly my @ENVIRONMENT => qw(FILESYNC_HOME FILESYNC_CONFIG FILESYNC_SETTINGS HOME USERPROFILE);

# app_env(): the App__FileSync__* and UNIVERSAL__* variables of the tester,
# which would leak their settings into the expectations.
sub app_env {
	return grep { /\A(?:App__FileSync|UNIVERSAL)__/i } keys %ENV;
}

subtest 'Config::home_dir and client_config_path' => sub {
	# FILESYNC_HOME, else HOME/.filesync, else USERPROFILE/.filesync; an
	# empty variable counts as unset; with none of them, config.no_home.
	local @ENV{@ENVIRONMENT};
	delete @ENV{@ENVIRONMENT};

	$ENV{FILESYNC_HOME} = '/state/here';
	$ENV{HOME} = '/home/me';
	my ($home) = keeps_globals('home_dir', sub { App::FileSync::Config::home_dir() });
	is($home, '/state/here', 'FILESYNC_HOME wins');
	returns_ok($home, { type => 'string', min => 1 }, 'a path');
	covered('Config::home_dir/filesync_home');

	$ENV{FILESYNC_HOME} = '';
	is(App::FileSync::Config::home_dir(), File::Spec->catdir('/home/me', '.filesync'), 'an empty FILESYNC_HOME: HOME/.filesync');
	delete $ENV{HOME};
	$ENV{USERPROFILE} = 'C:/Users/me';
	is(App::FileSync::Config::home_dir(), File::Spec->catdir('C:/Users/me', '.filesync'), 'then USERPROFILE');
	covered('Config::home_dir/home');

	is(App::FileSync::Config::client_config_path(), File::Spec->catfile('C:/Users/me', '.filesync', 'config.json'), 'config.json in the home dir');
	covered('Config::client_config_path/default');
	$ENV{FILESYNC_CONFIG} = '/etc/filesync.json';
	is((keeps_globals('client_config_path', sub { App::FileSync::Config::client_config_path() }))[0], '/etc/filesync.json', 'FILESYNC_CONFIG wins');
	covered('Config::client_config_path/explicit');

	$ENV{FILESYNC_CONFIG} = '';
	delete $ENV{USERPROFILE};
	my $no_home = 'Cannot determine your home directory; set FILESYNC_HOME';
	is(error_of(sub { App::FileSync::Config::home_dir() }), $no_home, 'config.no_home');
	covered('Config::home_dir/config.no_home');
	is(error_of(sub { App::FileSync::Config::client_config_path() }), $no_home, 'client_config_path: config.no_home');
	covered('Config::client_config_path/config.no_home');
};

subtest 'Config::default_client_config' => sub {
	my ($config) = keeps_globals('default_client_config', sub { App::FileSync::Config::default_client_config() });
	is_deeply($config, { version => 1, ssh => { command => 'ssh', extra_args => [] }, repos => {} }, 'version, ssh and no repos');
	returns_ok($config, {
		type => 'hashref',
		schema => { version => { type => 'integer' }, ssh => { type => 'hashref' }, repos => { type => 'hashref' } },
	}, 'the documented shape');
	$config->{repos}{x} = 1;
	is_deeply(App::FileSync::Config::default_client_config()->{repos}, {}, 'a new hashref every time');
	covered('Config::default_client_config/hashref');
};

subtest 'Config::load_client and save_client' => sub {
	my $dir = tempdir(DIR => $SCRATCH);
	my $path = File::Spec->catfile($dir, 'sub', 'config.json');
	local @ENV{@ENVIRONMENT};
	delete @ENV{@ENVIRONMENT};
	$ENV{FILESYNC_CONFIG} = $path;

	my $config = { version => 1, repos => { docs => { root => '/d' } }, ssh => { command => 'ssh' } };
	my ($written) = keeps_globals('save_client', sub { App::FileSync::Config::save_client($config) });
	is($written, $path, 'returns the path, by default client_config_path');
	ok(-f $path, 'the file was written, its directory created');
	my $other = File::Spec->catfile($dir, 'other.json');
	is(App::FileSync::Config::save_client($config, $other), $other, 'an explicit path');
	covered('Config::save_client/path');

	my ($loaded) = keeps_globals('load_client', sub { App::FileSync::Config::load_client() });
	is_deeply($loaded, $config, 'what was saved comes back');
	is_deeply(App::FileSync::Config::load_client($other), $config, 'from an explicit path');
	write_atomic($other, '{"version":1,"repos":[],"ssh":"x"}');
	is_deeply(App::FileSync::Config::load_client($other), { version => 1, repos => {}, ssh => { command => 'ssh', extra_args => [] } },
		'repos and ssh are always hashes');
	covered('Config::load_client/config');

	is_deeply(App::FileSync::Config::load_client(File::Spec->catfile($dir, 'missing.json')),
		App::FileSync::Config::default_client_config(), 'a missing file: the default');
	covered('Config::load_client/default');

	write_atomic($other, '{not json');
	like(error_of(sub { App::FileSync::Config::load_client($other) }), qr/\ACannot parse \Q$other\E: \S/, 'config.parse');
	covered('Config::load_client/config.parse');
	write_atomic($other, '[1,2]');
	is(error_of(sub { App::FileSync::Config::load_client($other) }), "$other is not a JSON object", 'config.not_object');
	covered('Config::load_client/config.not_object');

	SKIP: {
		skip_states('permissions are not enforced here', 2, 'Config::load_client/io.read', 'Config::save_client/io.temp') unless $CAN_DENY;
		chmod 0, $other;
		like(error_of(sub { App::FileSync::Config::load_client($other) }), qr/\ACannot read \Q$other\E: \S/, 'io.read');
		covered('Config::load_client/io.read');
		my $locked = read_only_dir('client-config-locked');
		like(error_of(sub { App::FileSync::Config::save_client($config, File::Spec->catfile($locked, 'c.json')) }),
			qr/\ACannot create a temporary file in \Q$locked\E: \S/, 'save_client: io.temp');
		covered('Config::save_client/io.temp');
		chmod $CONFIG{writable}, $locked;
	}
};

subtest 'Config::repo_meta_dir and repo_config_path' => sub {
	my ($meta) = keeps_globals('repo_meta_dir', sub { App::FileSync::Config::repo_meta_dir('/srv/fs', 'docs') });
	is($meta, File::Spec->catdir('/srv/fs', '.filesync', 'repos', 'docs'), 'ROOT/.filesync/repos/REPO');
	covered('Config::repo_meta_dir/path');
	is(App::FileSync::Config::repo_config_path('/srv/fs', 'docs'), File::Spec->catfile($meta, 'config.json'), '.../config.json');
	covered('Config::repo_config_path/path');
};

subtest 'Config::default_repo_config' => sub {
	my ($config) = keeps_globals('default_repo_config', sub { App::FileSync::Config::default_repo_config('docs') });
	is($config->{name}, 'docs', 'the name');
	is($config->{trash_days}, 30, '30 days of trash');
	is($config->{max_deletes}, 200, 'at most 200 deletions');
	is($config->{max_delete_percent}, 10, 'or 10% of known files');
	is($config->{conflicts}, 'inline', 'inline conflict copies');
	ok($config->{preserve_mode}, 'modes preserved');
	ok(!$config->{allow_symlinks}, 'symlinks not followed');
	is_deeply($config->{clients}, {}, 'no clients');
	is_deeply($config->{ignore}, [ @App::FileSync::Config::DEFAULT_IGNORE ], 'the default ignore list');
	push @{ $config->{ignore} }, 'mine';
	isnt(scalar @{ App::FileSync::Config::default_repo_config('docs')->{ignore} }, scalar @{ $config->{ignore} }, 'a new list every time');
	returns_ok($config, { type => 'hashref' }, 'a hashref');
	covered('Config::default_repo_config/hashref');

	is(error_of(sub { App::FileSync::Config::default_repo_config() }), "default_repo_config: 'name' is required", 'args.missing');
	is(error_of(sub { App::FileSync::Config::default_repo_config('') }), "default_repo_config: 'name' must be at least 1 character long",
		'an empty name');
	covered('Config::default_repo_config/args.missing');
};

subtest 'Config::load_repo and save_repo' => sub {
	my $root = tempdir(DIR => $SCRATCH);
	my $config = App::FileSync::Config::default_repo_config('docs');

	my ($path) = keeps_globals('save_repo', sub { App::FileSync::Config::save_repo($root, 'docs', $config) });
	is($path, App::FileSync::Config::repo_config_path($root, 'docs'), 'returns the path written');
	ok(-f $path, 'the metadata directory and file were created');
	covered('Config::save_repo/path');

	my ($loaded) = keeps_globals('load_repo', sub { App::FileSync::Config::load_repo($root, 'docs') });
	is($loaded->{name}, 'docs', 'the saved policy comes back');
	is_deeply($loaded->{ignore}, $config->{ignore}, 'with its ignore list');
	App::FileSync::Config::save_repo($root, 'bare', { name => 'bare', ignore => 'x', clients => [] });
	my $bare = App::FileSync::Config::load_repo($root, 'bare');
	is_deeply($bare->{ignore}, [ @App::FileSync::Config::DEFAULT_IGNORE ], 'ignore is always an array');
	is_deeply($bare->{clients}, {}, 'clients is always a hash');
	covered('Config::load_repo/config');

	is(error_of(sub { App::FileSync::Config::load_repo($root, '../etc') }), "Bad repo name: bad repo name '../etc'", 'load: config.bad_repo');
	covered('Config::load_repo/config.bad_repo');
	is(error_of(sub { App::FileSync::Config::save_repo($root, 'a b', {}) }), "Bad repo name: bad repo name 'a b'", 'save: config.bad_repo');
	covered('Config::save_repo/config.bad_repo');

	is(error_of(sub { App::FileSync::Config::load_repo($root, 'nothing') }),
		"No such repo 'nothing' under $root (run filesync-admin repo create)", 'config.no_repo');
	covered('Config::load_repo/config.no_repo');

	write_atomic($path, '{"broken"');
	like(error_of(sub { App::FileSync::Config::load_repo($root, 'docs') }), qr/\ACannot parse \Q$path\E: \S/, 'config.parse');
	covered('Config::load_repo/config.parse');
	write_atomic($path, '"a string"');
	is(error_of(sub { App::FileSync::Config::load_repo($root, 'docs') }), "$path is not a JSON object", 'config.not_object');
	covered('Config::load_repo/config.not_object');

	SKIP: {
		skip_states('permissions are not enforced here', 2, 'Config::load_repo/io.read', 'Config::save_repo/io.mkdir') unless $CAN_DENY;
		chmod 0, $path;
		like(error_of(sub { App::FileSync::Config::load_repo($root, 'docs') }), qr/\ACannot read \Q$path\E: \S/, 'io.read');
		covered('Config::load_repo/io.read');
		my $locked = read_only_dir('repo-config-locked');
		like(error_of(sub { App::FileSync::Config::save_repo($locked, 'docs', {}) }), qr/\ACannot create directory \S+: \S/, 'io.mkdir');
		covered('Config::save_repo/io.mkdir');
		chmod $CONFIG{writable}, $locked;
	}
};

# ============================================================================
# App::FileSync::Settings
# ============================================================================

# settings_env($code): run $code with a fresh home and none of the tester's
# settings in the environment.
sub settings_env {
	my ($code) = @_;

	my $home = tempdir(DIR => $SCRATCH);
	local @ENV{ @ENVIRONMENT, app_env() };
	delete @ENV{ @ENVIRONMENT, app_env() };
	$ENV{HOME} = $home;
	return $code->($home);
}

# settings_file($home, \%section): write ~/.conf/app-filesync.json.
sub settings_file {
	my ($home, $section) = @_;

	my $path = File::Spec->catfile($home, '.conf', 'app-filesync.json');
	write_atomic($path, json_encode({ App__FileSync => $section }));
	return $path;
}

Readonly my %SETTING_DEFAULTS => (
	log_level       => 'warning',
	log_format      => '%level%: %message%',
	log_file        => '',
	ssh_identity    => '',
	ssh_known_hosts => '',
	server_command  => 'filesync-server',
);

subtest 'Settings::config_file' => sub {
	settings_env(sub {
		my ($home) = @_;

		my ($given) = keeps_globals('config_file', sub { App::FileSync::Settings::config_file('/explicit/path.json') });
		is($given, '/explicit/path.json', 'an explicit path, even one that does not exist');
		covered('Settings::config_file/given');

		is(App::FileSync::Settings::config_file(), undef, 'no file: undef');
		$ENV{FILESYNC_SETTINGS} = File::Spec->catfile($home, 'missing.json');
		is(App::FileSync::Settings::config_file(), undef, 'FILESYNC_SETTINGS naming a missing file: undef');
		covered('Settings::config_file/undef');

		delete $ENV{FILESYNC_SETTINGS};
		my $path = settings_file($home, {});
		is(App::FileSync::Settings::config_file(), $path, '~/.conf/app-filesync.json when it exists');
		my $other = File::Spec->catfile($home, 'other.json');
		write_atomic($other, '{}');
		$ENV{FILESYNC_SETTINGS} = $other;
		is(App::FileSync::Settings::config_file(''), $other, 'FILESYNC_SETTINGS when it exists; an empty argument is no argument');
		covered('Settings::config_file/found');
	});
};

subtest 'Settings::load' => sub {
	settings_env(sub {
		my ($home) = @_;

		my ($settings) = keeps_globals('load', sub { App::FileSync::Settings::load() });
		is_deeply({ map { $_ => $settings->{$_} } @App::FileSync::Settings::SETTING_KEYS }, \%SETTING_DEFAULTS, 'the built-in defaults');
		ok(!exists $settings->{logger}, 'no internal keys leak out');
		returns_ok($settings, { type => 'hashref' }, 'a hashref');
		covered('Settings::load/defaults');

		settings_file($home, { log_level => 'info', ssh_identity => '~/.ssh/id' });
		my $from_file = App::FileSync::Settings::load();
		is($from_file->{log_level}, 'info', 'the settings file overlays the defaults');
		is($from_file->{ssh_identity}, '~/.ssh/id', '... for every key it names');
		is($from_file->{server_command}, 'filesync-server', '... leaving the others');
		covered('Settings::load/file');

		local $ENV{App__FileSync__log_level} = 'debug';
		is(App::FileSync::Settings::load()->{log_level}, 'debug', 'an App__FileSync__ variable overrides the file');
		covered('Settings::load/env');

		my $missing = File::Spec->catfile($home, 'missing.json');
		like(error_of(sub { App::FileSync::Settings::load(config_file => $missing) }), qr/\Q$missing\E/, 'an explicit missing file dies');
		covered('Settings::load/missing_file');

		like(error_of(sub { App::FileSync::Settings::load(config_dirs => 'x') }), qr/\ASettings::load: .*\bconfig_dirs\b/, 'args.invalid');
		covered('Settings::load/args.invalid');
	});
};

subtest 'Settings::explain' => sub {
	settings_env(sub {
		my ($home) = @_;

		my ($report) = keeps_globals('explain', sub { App::FileSync::Settings::explain() });
		returns_ok($report, {
			type => 'hashref',
			schema => { settings_file => { type => 'string', optional => 1 }, settings => { type => 'arrayref' } },
		}, 'the documented shape');
		is($report->{settings_file}, undef, 'no settings file');
		is_deeply([ map { $_->{key} } @{ $report->{settings} } ], [ @App::FileSync::Settings::SETTING_KEYS ], 'one row per key, in order');
		is_deeply($report->{settings}[0], { key => 'log_level', value => 'warning', source => 'default', label => 'built-in default' },
			'a default row');
		covered('Settings::explain/default');

		{
			local $ENV{App__FileSync__log_level} = 'debug';
			my ($row) = grep { $_->{key} eq 'log_level' } @{ App::FileSync::Settings::explain()->{settings} };
			# The label is the name as the environment spells it: Windows keeps
			# environment names in upper case.
			my ($spelled) = grep { lc $_ eq lc 'App__FileSync__log_level' } keys %ENV;
			is_deeply($row, { key => 'log_level', value => 'debug', source => 'env', label => $spelled },
				'an environment variable is named');
		}
		covered('Settings::explain/env');

		my $path = settings_file($home, { server_command => '/opt/bin/filesync-server' });
		my $with_file = App::FileSync::Settings::explain();
		is($with_file->{settings_file}, $path, 'the settings file is reported');
		my ($row) = grep { $_->{key} eq 'server_command' } @{ $with_file->{settings} };
		is_deeply($row, { key => 'server_command', value => '/opt/bin/filesync-server', source => 'file', label => "$path [App__FileSync]" },
			'a file row names the file and its section');
		covered('Settings::explain/file');

		# A value no modelled layer supplied: the merge is made to invent one.
		unlink $path;
		my $real = \&Object::Configure::configure;
		my $guard = mock_scoped 'Object::Configure::configure' => sub {
			my $settings = $real->(@_);
			$settings->{log_format} = 'from somewhere else';
			return $settings;
		};
		my ($merged) = grep { $_->{key} eq 'log_format' } @{ App::FileSync::Settings::explain()->{settings} };
		is_deeply($merged, { key => 'log_format', value => 'from somewhere else', source => 'merged', label => 'unknown source' },
			'merged, not claimed as a default');
		covered('Settings::explain/merged');
	});
};

subtest 'Settings::explain_repos' => sub {
	my $config = {
		repos => {
			b_local => { transport => 'local', root => '/x' },
			a_ssh   => { server => 'host', identity => '~/.ssh/repo_key', port => 2222 },
		},
	};
	my $report = { settings => [
		{ key => 'ssh_identity', value => '~/.ssh/process', label => 'process file' },
		{ key => 'server_command', value => '/opt/filesync-server', label => 'process file' },
		{ key => 'ssh_known_hosts', value => '', label => 'built-in default' },
	] };

	my ($repos) = keeps_globals('explain_repos', sub {
		App::FileSync::Settings::explain_repos(config => $config, report => $report, config_file => '/c.json');
	});
	returns_ok($repos, { type => 'arrayref' }, 'an arrayref');
	is_deeply([ map { $_->{repo} } @{$repos} ], [ 'a_ssh', 'b_local' ], 'in name order');
	my ($ssh, $local) = @{$repos};
	is($ssh->{transport}, 'ssh', 'ssh is the default transport');
	is($ssh->{server}, 'host', 'the server it records');
	my %row = map { $_->{key} => $_ } @{ $ssh->{ssh} };

	is_deeply($row{ssh_identity}, { key => 'ssh_identity', value => '~/.ssh/repo_key', source => 'repo', label => '/c.json [a_ssh]' },
		"the repo's own entry wins");
	is_deeply($row{port}, { key => 'port', repo_only => 1, value => 2222, source => 'repo', label => '/c.json [a_ssh]' },
		'port is repo-only');
	covered('Settings::explain_repos/repo');

	is_deeply($row{server_command}, { key => 'server_command', value => '/opt/filesync-server', source => 'process', label => 'process file' },
		'then the process settings');
	covered('Settings::explain_repos/process');

	is_deeply($row{ssh_known_hosts}, { key => 'ssh_known_hosts', value => '', source => 'default', label => 'ssh default' },
		"then ssh's own default");
	is_deeply($row{host_key_checking}, { key => 'host_key_checking', repo_only => 1, value => 'yes', source => 'default', label => 'ssh default' },
		'host_key_checking defaults to yes');
	covered('Settings::explain_repos/default');

	is($local->{ssh}, undef, 'the local transport never runs ssh');
	ok(!exists $local->{server}, 'no server recorded: none reported');
	is_deeply(App::FileSync::Settings::explain_repos(), [], 'no config: no repos');
	my $unlabelled = App::FileSync::Settings::explain_repos(config => { repos => { r => { identity => 'k' } } });
	is($unlabelled->[0]{ssh}[0]{label}, '[r]', 'no config file: the label is the repo alone');
	covered('Settings::explain_repos/local');

	like(error_of(sub { App::FileSync::Settings::explain_repos(config => 'x') }), qr/\ASettings::explain_repos: .*\bconfig\b/, 'args.invalid');
	covered('Settings::explain_repos/args.invalid');
};

subtest 'Settings::logger' => sub {
	# The level actually in force is observed through what reaches the log
	# file, which is the only thing a user can see.
	settings_env(sub {
		my ($home) = @_;
		my $log = File::Spec->catfile($home, 'logs', 'deep', 'filesync.log');
		settings_file($home, { log_file => $log, log_format => '%level%|%message%', log_level => 'warning' });
		my $logged = sub {
			my ($logger) = @_;
			# Only what this logger wrote: Windows cannot remove a log file
			# another logger still has open, so earlier lines may remain, and
			# its lines end in CRLF.
			my $before = -e $log ? -s $log : 0;
			$logger->debug('d');
			$logger->warn('w');
			$logger->error('e');
			return [] unless -e $log;
			return [ map { (split /\|/)[1] } grep { length } split /\r?\n/, substr(read_text($log), $before) ];
		};

		my ($logger) = keeps_globals('logger', sub { App::FileSync::Settings::logger() });
		isa_ok($logger, 'Log::Abstraction');
		ok(-d File::Spec->catdir($home, 'logs', 'deep'), "log_file's directory is created");
		is_deeply($logged->($logger), [ 'w', 'e' ], 'the settings level: warnings and errors');
		covered('Settings::logger/logger', 'Settings::logger/log_file');

		unlink $log;
		is_deeply($logged->(App::FileSync::Settings::logger(verbose => 1)), [ 'd', 'w', 'e' ], 'verbose: debug too');
		covered('Settings::logger/verbose');
		unlink $log;
		is_deeply($logged->(App::FileSync::Settings::logger(quiet => 1)), [ 'e' ], 'quiet: errors only');
		covered('Settings::logger/quiet');
		unlink $log;
		is_deeply($logged->(App::FileSync::Settings::logger(level => 'debug')), [ 'd', 'w', 'e' ], 'level beats the settings file');

		my $valid = join ', ', @App::FileSync::Settings::VALID_LEVELS;
		is(error_of(sub { App::FileSync::Settings::logger(level => 'loud') }), "Invalid log_level 'loud' (want $valid)", 'settings.bad_level');
		covered('Settings::logger/settings.bad_level');

		my $file = File::Spec->catfile($home, 'plain');
		write_atomic($file, '');
		settings_file($home, { log_file => File::Spec->catfile($file, 'x.log') });
		like(error_of(sub { App::FileSync::Settings::logger() }), qr/\ACannot create directory \Q$file\E: \S/, 'io.mkdir');
		covered('Settings::logger/io.mkdir');
	});
};

# ============================================================================
# App::FileSync::Protocol
# ============================================================================

# loopback(%extra): a connection whose output is its own input, through a
# real pipe (sysread needs one).  Payloads stay under the pipe's buffer.
sub loopback {
	pipe(my $reader, my $writer) or die "pipe: $!";
	return (App::FileSync::Protocol->new(in => $reader, out => $writer, @_), $writer);
}

Readonly my %PROTO => (
	small     => 100,
	big       => 20_000,
	limit     => 1000,
	max_line  => 16,
);

subtest 'Protocol::new' => sub {
	my ($proto) = keeps_globals('Protocol->new', sub { (loopback())[0] });
	isa_ok($proto, 'App::FileSync::Protocol');
	ok($proto->{out}->autoflush, 'out autoflushes');
	covered('Protocol::new/object');

	is(error_of(sub { App::FileSync::Protocol->new(out => \*STDOUT) }), "Protocol->new: 'in' is required", 'args.missing');
	covered('Protocol::new/args.missing');
	like(error_of(sub { App::FileSync::Protocol->new(in => 'x', out => \*STDOUT) }), qr/\AProtocol->new: .*'in'/, 'args.invalid');
	covered('Protocol::new/args.invalid');
};

subtest 'Protocol::send and recv' => sub {
	my ($proto, $writer) = loopback();

	my ($sent) = keeps_globals('send', sub { $proto->send({ op => 'hello', path => "caf\xe9" }) });
	is($sent, 1, 'send returns 1');
	covered('Protocol::send/1');
	my ($got) = keeps_globals('recv', sub { $proto->recv() });
	is_deeply($got, { op => 'hello', path => "caf\xe9" }, 'recv decodes it, bytes intact');
	returns_ok($got, { type => 'hashref' }, 'a hashref');
	is($proto->transport_failed, 0, 'nothing failed yet');
	covered('Protocol::recv/message', 'Protocol::transport_failed/0');

	$proto->send_bytes("{oops\n");
	like(error_of(sub { $proto->recv() }), qr/\AProtocol: malformed message from the peer: \S/, 'protocol.malformed');
	covered('Protocol::recv/protocol.malformed');
	$proto->send_bytes("[1]\n");
	is(error_of(sub { $proto->recv() }), 'Protocol: message is not an object', 'protocol.not_object');
	covered('Protocol::recv/protocol.not_object');
	is($proto->transport_failed, 0, 'a protocol error is not a transport failure');

	close $writer;
	is(error_of(sub { $proto->recv() }), 'Protocol: connection closed by the peer', 'protocol.eof');
	is($proto->transport_failed, 1, 'end of file counts as a transport failure');
	covered('Protocol::recv/protocol.eof', 'Protocol::transport_failed/1');

	my $file = File::Spec->catfile(tempdir(DIR => $SCRATCH), 'write-only');
	open my $write_only, '>', $file or die "open: $!";
	my $broken = App::FileSync::Protocol->new(in => $write_only, out => \*STDERR);
	{
		local $SIG{__WARN__} = sub { };
		like(error_of(sub { $broken->recv() }), qr/\AProtocol: read error: \S/, 'protocol.read_failed');
	}
	is($broken->transport_failed, 1, '... a transport failure');
	covered('Protocol::recv/protocol.read_failed');

	SKIP: {
		skip_states("no $CONFIG{dev_full}", 2, 'Protocol::send/protocol.write_failed') unless -c $CONFIG{dev_full};
		open my $full, '>', $CONFIG{dev_full} or die "open: $!";
		push @FULL_HANDLES, $full;
		my $stuck = App::FileSync::Protocol->new(in => \*STDIN, out => $full);
		like(error_of(sub { $stuck->send({ op => 'x' }) }), qr/\AProtocol: cannot write to the connection: \S/, 'protocol.write_failed');
		is($stuck->transport_failed, 1, '... a transport failure');
		covered('Protocol::send/protocol.write_failed');
	}
};

subtest 'Protocol::send_bytes, read_line and read_bytes' => sub {
	my ($proto) = loopback();

	my ($sent) = keeps_globals('send_bytes', sub { $proto->send_bytes("first line\nrest") });
	is($sent, 1, 'send_bytes returns 1');
	covered('Protocol::send_bytes/1');
	is($proto->send_bytes(''), 1, 'an empty string: 1');
	is($proto->send_bytes(undef), 1, 'undef: 1');
	is($proto->bytes_sent, 0, 'raw bytes are not counted');
	covered('Protocol::send_bytes/nothing');

	my ($line) = keeps_globals('read_line', sub { $proto->read_line() });
	is($line, 'first line', 'read_line: up to the newline, without it');
	covered('Protocol::read_line/line');
	my ($bytes) = keeps_globals('read_bytes', sub { $proto->read_bytes(4) });
	is($bytes, 'rest', 'read_bytes: exactly the length');
	is($proto->read_bytes(0), '', 'zero bytes');
	covered('Protocol::read_bytes/bytes');
	is(error_of(sub { $proto->read_bytes(-1) }), 'Protocol: negative payload length', 'protocol.negative');
	covered('Protocol::read_bytes/protocol.negative');

	local $App::FileSync::Protocol::MAX_LINE = $PROTO{max_line};
	$proto->send_bytes('x' x ($PROTO{max_line} * 2));
	my $more = 'y' x ($PROTO{max_line} * 2);
	$proto->send_bytes($more);
	is(error_of(sub { $proto->read_line() }), "Protocol: a message from the peer is longer than $PROTO{max_line} bytes",
		'protocol.line_too_long');
	covered('Protocol::read_line/protocol.line_too_long');
};

subtest 'Protocol::send_data, read_data and the byte counters' => sub {
	my ($proto) = loopback();

	my $small = 'a' x $PROTO{small};
	my ($sent) = keeps_globals('send_data', sub { $proto->send_data({ op => 'put' }, $small) });
	is($sent, 1, 'send_data returns 1');
	my $header = $proto->recv();
	is_deeply($header, { op => 'put', len => $PROTO{small} }, 'a short payload is sent as it is, with len');
	covered('Protocol::send_data/plain');
	my ($payload) = keeps_globals('read_data', sub { $proto->read_data($header) });
	is($payload, $small, 'read_data returns the payload');
	covered('Protocol::read_data/payload');

	my $big = 'abc' x $PROTO{big};
	$proto->send_data({ op => 'put' }, $big);
	my $zipped = $proto->recv();
	is($zipped->{z}, 1, 'a compressible payload is deflated: z');
	cmp_ok($zipped->{len}, '<', length $big, '... and len is the smaller wire length');
	covered('Protocol::send_data/compressed');
	is($proto->read_data($zipped), $big, 'read_data inflates it');

	is($proto->bytes_sent, $PROTO{small} + $zipped->{len}, 'bytes_sent counts payload wire bytes');
	returns_ok($proto->bytes_sent, { type => 'integer', min => 0 }, 'a count');
	covered('Protocol::bytes_sent/count');
	is($proto->bytes_received, $PROTO{small} + $zipped->{len}, 'bytes_received too');
	covered('Protocol::bytes_received/count');

	$proto->send_data({ op => 'empty' });
	my $empty = $proto->recv();
	is_deeply([ $empty->{len}, $proto->read_data($empty) ], [ 0, '' ], 'no payload: len 0, nothing read');

	is(error_of(sub { $proto->read_data({ len => 'ten' }) }), 'Protocol: bad payload length', 'protocol.bad_length');
	{
		local $App::FileSync::Protocol::MAX_WIRE = $PROTO{limit};
		is(error_of(sub { $proto->read_data({ len => $PROTO{limit} + 1 }) }), 'Protocol: bad payload length', 'over MAX_WIRE');
	}
	covered('Protocol::read_data/protocol.bad_length');

	$proto->send_bytes('not deflate data');
	is(error_of(sub { $proto->read_data({ len => 16, z => 1 }) }), 'Protocol: corrupt compressed payload', 'protocol.corrupt');
	covered('Protocol::read_data/protocol.corrupt');

	{
		local $App::FileSync::Protocol::MAX_INFLATED = $PROTO{limit};
		$proto->send_data({}, 'z' x $PROTO{big});
		my $bomb = $proto->recv();
		is(error_of(sub { $proto->read_data($bomb) }), 'Protocol: compressed payload expands beyond the limit', 'protocol.too_large');
		covered('Protocol::read_data/protocol.too_large');
	}

	{
		# zlib refusing to start an inflater cannot be arranged honestly.
		my $guard = mock_scoped 'Compress::Raw::Zlib::Inflate::new' => sub { return (undef, -2) };
		is(error_of(sub { $proto->read_data({ len => 0, z => 1 }) }), 'Protocol: cannot decompress the payload', 'protocol.inflate');
		covered('Protocol::read_data/protocol.inflate');
	}
};

subtest 'Protocol::close and language' => sub {
	my ($proto) = loopback();

	my ($closed) = keeps_globals('close', sub { $proto->close() });
	is($closed, 1, 'close returns 1');
	covered('Protocol::close/1');
	is_deeply([ $proto->close() ], [], 'a second close returns nothing');
	covered('Protocol::close/again');
	is(error_of(sub { $proto->send({}) }), 'Protocol: connection is closed', 'send after close: protocol.closed');
	is(error_of(sub { $proto->send_bytes('x') }), 'Protocol: connection is closed', 'send_bytes too');
	covered('Protocol::send/protocol.closed');

	App::FileSync::I18N::register($CONFIG{test_language} => { 'protocol.closed' => 'zu' });
	my ($german) = loopback(language => $CONFIG{test_language});
	$german->close;
	is(error_of(sub { $german->send({}) }), 'zu', 'errors are in the connection language');
	covered('Protocol::language');
	App::FileSync::I18N::unregister($CONFIG{test_language});
};

# ============================================================================
# App::FileSync::Process
# ============================================================================

subtest 'Process::spawn' => sub {
	# The child copies a line from its standard input to its standard output
	# and a note to its standard error, which must land on the descriptor
	# given, never on the output pipe.
	my $err_file = File::Spec->catfile(tempdir(DIR => $SCRATCH), 'stderr');
	open my $err, '>', $err_file or die "open: $!";
	# No double quotes: Windows passes the arguments as one command line, and
	# Perl does not escape quotes inside them.  Raw output keeps LF endings.
	my $script = 'binmode STDOUT; binmode STDERR; $| = 1; print STDERR qq{note\n}; my $line = <STDIN>; print qq{got $line}';

	my ($child) = keeps_globals('spawn', sub { App::FileSync::Process::spawn(command => [ $^X, '-e', $script ], stderr => fileno($err)) });
	returns_ok($child, {
		type => 'hashref',
		schema => { pid => { type => 'integer', min => 1 }, writer => { type => 'handle' }, reader => { type => 'handle' } },
	}, 'pid, writer and reader');
	print { $child->{writer} } "ping\n";
	close $child->{writer};
	is(readline($child->{reader}), "got ping\n", 'the pipes reach the child, and the writer needs no flush');
	ok(!defined readline($child->{reader}), 'nothing else on its standard output');
	close $child->{reader};
	App::FileSync::Process::reap(pid => $child->{pid});
	close $err;
	is(read_text($err_file), "note\n", 'its standard error went where it was told');
	covered('Process::spawn/child');

	my $missing = File::Spec->catfile($SCRATCH, 'no-such-program');
	my $enoent = do { local $! = ENOENT; "$!" };
	is(error_of(sub { App::FileSync::Process::spawn(command => [ $missing ], stderr => fileno(STDERR)) }),
		"Cannot start '$missing': $enoent", 'process.spawn');
	covered('Process::spawn/process.spawn');

	is(error_of(sub { App::FileSync::Process::spawn(stderr => 2) }), "Process::spawn: 'command' is required", 'args.missing');
	is(error_of(sub { App::FileSync::Process::spawn(command => [], stderr => 2) }), "Process::spawn: 'command' must have at least 1 entry",
		'an empty command');
	covered('Process::spawn/args.missing');

	SKIP: {
		skip_states('Windows only', 1, 'Process::spawn/process.inherit') unless $^O eq $CONFIG{win32};
		my $guard = mock_scoped 'Win32API::File::SetHandleInformation' => sub { 0 };
		like(error_of(sub { App::FileSync::Process::spawn(command => [ $^X, '-e', '1' ], stderr => fileno(STDERR)) }),
			qr/\ACannot stop a child process inheriting a pipe: /, 'process.inherit');
		covered('Process::spawn/process.inherit');
	}
};

subtest 'Process::reap' => sub {
	my $start = sub { App::FileSync::Process::spawn(command => [ $^X, '-e', $_[0] ], stderr => fileno(STDERR)) };

	my $exits = $start->('exit 3');
	close $exits->{writer};
	my ($end) = keeps_globals('reap', sub { App::FileSync::Process::reap(pid => $exits->{pid}) });
	is_deeply($end, { status => 3, signal => 0, killed => 0 }, 'the exit status of a child that ended by itself');
	returns_ok($end, {
		type => 'hashref',
		schema => {
			status => { type => 'integer', min => -1 },
			signal => { type => 'integer', min => 0 },
			killed => { type => 'integer', memberof => [ 0, 1 ] },
		},
	}, 'the documented shape');
	is($? >> 8, 3, '$? is set');
	covered('Process::reap/exited');

	is_deeply(App::FileSync::Process::reap(pid => $exits->{pid}), { status => -1, signal => 0, killed => 0 }, 'already reaped: status -1');
	covered('Process::reap/already_reaped');

	my $sleeper = $start->('sleep 60');
	my $reaped = App::FileSync::Process::reap(pid => $sleeper->{pid}, grace => 0.2);
	is($reaped->{killed}, 1, 'a child still running after the grace period is stopped');
	ok($reaped->{signal} > 0 || $^O eq $CONFIG{win32}, '... by a signal') or verbose(explain($reaped));
	ok(!kill(0, $sleeper->{pid}), '... and is gone');
	covered('Process::reap/killed');

	is(error_of(sub { App::FileSync::Process::reap() }), "Process::reap: 'pid' is required", 'args.missing');
	covered('Process::reap/args.missing');
};

# ============================================================================
# App::FileSync::Transport::Local and Transport::SSH
# ============================================================================

# A stand-in for filesync-server and for ssh: it prints its arguments as the
# first line, then echoes its input.  STUB_EXIT sets its exit status,
# STUB_SIGNAL makes it kill itself and STUB_SLEEP makes it hang after its
# input ends.
my $STUB = File::Spec->catfile($SCRATCH, 'stub-program');
write_atomic($STUB, <<"STUB");
#!$^X
\$| = 1;
binmode STDOUT;
binmode STDERR;
print STDERR "  first complaint\\n\\n\\nsecond complaint  \\n";
print join("\\t", \@ARGV), "\\n";
print while <STDIN>;
kill 'KILL', \$\$ if \$ENV{STUB_SIGNAL};
sleep \$ENV{STUB_SLEEP} if \$ENV{STUB_SLEEP};
exit(\$ENV{STUB_EXIT} || 0);
STUB
chmod oct('755'), $STUB;

# ssh is started as a program, and Windows cannot run a #! script, so there
# the stand-in for ssh is a batch wrapper that runs the stub with this perl.
# Perl starts a .cmd through cmd.exe; @echo off keeps cmd out of the pipe.
my $SSH_STUB = $STUB;
if ($^O eq $CONFIG{win32}) {
	$SSH_STUB = "$STUB.cmd";
	open my $wrapper, '>:raw', $SSH_STUB;
	print {$wrapper} "\@echo off\r\n\"$^X\" \"$STUB\" %*\r\n";
	close $wrapper;
}

subtest 'Transport::Local' => sub {
	my $transport;
	{
		# The stub's complaints go to this process's standard error, as the
		# POD says the server's do; they are discarded here.
		open my $saved, '>&', \*STDERR or die "dup: $!";
		open STDERR, '>', File::Spec->devnull or die "devnull: $!";
		($transport) = keeps_globals('Transport::Local->new', sub {
			App::FileSync::Transport::Local->new(root => '/srv/fs', repo => 'docs', client => 'pc', server_bin => $STUB);
		});
		open STDERR, '>&', $saved or die "restore: $!";
	}
	isa_ok($transport, 'App::FileSync::Transport::Local');
	covered('Local::new/transport');

	my ($writer) = keeps_globals('writer', sub { $transport->writer });
	returns_ok($writer, { type => 'handle' }, 'writer is a handle');
	covered('Local::writer/handle');
	my ($reader) = keeps_globals('reader', sub { $transport->reader });
	returns_ok($reader, { type => 'handle' }, 'reader is a handle');
	covered('Local::reader/handle');

	is(readline($reader), "--root\t/srv/fs\t--repo\tdocs\t--client\tpc\t--role\tclient\n", 'the server is started with its arguments; role defaults to client');
	print {$writer} "echo\n";
	is(readline($reader), "echo\n", 'the pipes reach it');

	is((keeps_globals('error_text', sub { $transport->error_text }))[0], '', 'error_text is empty');
	covered('Local::error_text/empty');

	my $pid = $transport->{pid};
	my ($closed) = keeps_globals('close', sub { $transport->close });
	is($closed, 1, 'close returns 1');
	is($transport->close, 1, '... every time');
	covered('Local::close/1');
	ok(!kill(0, $pid), 'the server has gone');

	open my $saved, '>&', \*STDERR or die "dup: $!";
	open STDERR, '>', File::Spec->devnull or die "devnull: $!";
	local $ENV{STUB_SLEEP} = 60;
	local $App::FileSync::Process::GRACE_SECONDS = 0.2;
	my $stuck = App::FileSync::Transport::Local->new(root => '/r', repo => 'r', client => 'c', role => 'replica', server_bin => $STUB);
	open STDERR, '>&', $saved or die "restore: $!";
	like(readline($stuck->reader), qr/--role\treplica\n\z/, 'a chosen role is passed on');
	my $stuck_pid = $stuck->{pid};
	is($stuck->close, 1, 'a server that never exits is stopped');
	ok(!kill(0, $stuck_pid), '... and has gone');
	covered('Local::close/stops_server');

	for my $what (qw(root repo client)) {
		my %args = (root => '/r', repo => 'r', client => 'c', server_bin => $STUB);
		delete $args{$what};
		is(error_of(sub { App::FileSync::Transport::Local->new(%args) }), "Local transport: no $what given", "transport.missing: $what");
	}
	covered('Local::new/transport.missing');
};

subtest 'Transport::SSH::new' => sub {
	my %good = (server => 'me@host', repo => 'docs', client => 'pc', command => $SSH_STUB);

	my ($ssh) = keeps_globals('Transport::SSH->new', sub {
		App::FileSync::Transport::SSH->new(%good, port => 2222, identity => '/k', known_hosts => '/kh',
			extra_args => [ '-v' ], host_key_checking => 'accept-new', server_command => '/opt/filesync-server');
	});
	isa_ok($ssh, 'App::FileSync::Transport::SSH');
	covered('SSH::new/transport');

	my ($argv) = keeps_globals('command', sub { $ssh->command });
	# CreateProcess cannot start a batch file, so Windows runs a .cmd ssh
	# through COMSPEC; the transport builds the same command line.
	my @batch_runner = $^O eq $CONFIG{win32} ? (($ENV{COMSPEC} || 'cmd.exe'), '/d', '/c') : ();
	is_deeply($argv, [
		@batch_runner,
		$SSH_STUB, '-T', '-o', 'BatchMode=yes', '-o', 'ServerAliveInterval=30', '-o', 'ConnectTimeout=10',
		'-o', 'StrictHostKeyChecking=accept-new', '-o', 'UserKnownHostsFile=/kh', '-i', '/k', '-p', 2222, '-v',
		'me@host', '/opt/filesync-server', '--repo', 'docs', '--client', 'pc', '--role', 'client', '--proto', 2,
	], 'the argv, with every option in place');
	push @{$argv}, 'tampered';
	isnt($ssh->command->[-1], 'tampered', 'command returns a copy');
	covered('SSH::command/argv');

	is((keeps_globals('exit_status', sub { $ssh->exit_status }))[0], undef, 'no exit status before close');
	covered('SSH::exit_status/undef');
	my ($reader) = keeps_globals('reader', sub { $ssh->reader });
	returns_ok($reader, { type => 'handle' }, 'reader is a handle');
	covered('SSH::reader/handle');
	my ($writer) = keeps_globals('writer', sub { $ssh->writer });
	returns_ok($writer, { type => 'handle' }, 'writer is a handle');
	covered('SSH::writer/handle');
	like(readline($reader), qr/\tme\@host\t\/opt\/filesync-server\t/, 'ssh was run with that argv');
	print {$writer} "over ssh\n";
	is(readline($reader), "over ssh\n", 'the pipes reach it');
	is($ssh->close, 1, 'close: ssh exited 0');
	is($ssh->exit_status, 0, 'exit_status after close');
	covered('SSH::exit_status/status');

	my $default = App::FileSync::Transport::SSH->new(%good);
	like(readline($default->reader), qr/StrictHostKeyChecking=yes\tme\@host\tfilesync-server\t--repo\tdocs\t--client\tpc\t--role\tclient\t--proto\t2\n\z/,
		'defaults: host key checking yes, filesync-server, role client');
	$default->close;

	for my $what (qw(server repo client)) {
		my %args = %good;
		delete $args{$what};
		is(error_of(sub { App::FileSync::Transport::SSH->new(%args) }), "SSH transport: no $what given", "transport.missing: $what");
	}
	covered('SSH::new/transport.missing');

	my %bad = (
		server            => '-oProxyCommand=x',
		role              => 'admin',
		server_command    => '-x',
		host_key_checking => 'no',
		port              => 0,
		known_hosts       => "a\nb",
		identity          => "k\0",
	);
	for my $field (sort keys %bad) {
		is(error_of(sub { App::FileSync::Transport::SSH->new(%good, $field => $bad{$field}) }),
			"SSH transport: bad $field '$bad{$field}'", "transport.bad_value: $field");
	}
	is(error_of(sub { App::FileSync::Transport::SSH->new(%good, port => 65_536) }), "SSH transport: bad port '65536'", 'port above 65535');
	is(error_of(sub { App::FileSync::Transport::SSH->new(%good, extra_args => [ "-o\nx" ]) }), "SSH transport: bad extra_args '-o\nx'",
		'an unsafe extra argument');
	covered('SSH::new/transport.bad_value');

	is(error_of(sub { App::FileSync::Transport::SSH->new(%good, repo => '../etc') }), "SSH transport: bad repo name '../etc'", 'transport.bad_id: repo');
	is(error_of(sub { App::FileSync::Transport::SSH->new(%good, client => 'a b') }), "SSH transport: bad client id 'a b'", 'transport.bad_id: client');
	covered('SSH::new/transport.bad_id');

	{
		my $guard = mock_scoped 'File::Temp::new' => sub { die "Error in tempfile() using template /tmp/XXXX: Could not create temp file /tmp/x: Permission denied at /x/File/Temp.pm line 1.\n" };
		like(error_of(sub { App::FileSync::Transport::SSH->new(%good) }),
			qr/\ACannot write \S+: Error in tempfile\(\) using template \S+: Could not create temp file \S+: Permission denied\z/, 'io.write');
	}
	covered('SSH::new/io.write');
};

subtest 'Transport::SSH::close and error_text' => sub {
	my %good = (server => 'host', repo => 'docs', client => 'pc', command => $SSH_STUB);

	my $ssh = App::FileSync::Transport::SSH->new(%good);
	my ($text) = keeps_globals('error_text', sub { $ssh->error_text });
	readline($ssh->reader);
	my ($closed) = keeps_globals('close', sub { $ssh->close });
	is($closed, 1, 'exit 0: close returns 1');
	covered('SSH::close/1');
	is($ssh->close, 1, 'a repeated close returns 1');
	covered('SSH::close/again');
	is($ssh->error_text, "first complaint\nsecond complaint", 'error_text: trimmed, blank lines collapsed');
	covered('SSH::error_text/text');

	local $ENV{STUB_EXIT} = 255;
	my $refused = App::FileSync::Transport::SSH->new(%good);
	readline($refused->reader);
	is($refused->close, 0, 'a nonzero exit: close returns 0');
	is($refused->exit_status, 255, '... and exit_status says why');
	local $ENV{STUB_EXIT} = 0;
	local $ENV{STUB_SIGNAL} = 1;
	my $signalled = App::FileSync::Transport::SSH->new(%good);
	readline($signalled->reader);
	is($signalled->close, 0, 'killed by a signal: close returns 0, though the exit status is 0');
	$ENV{STUB_SIGNAL} = 0;
	covered('SSH::close/0');

	local $ENV{STUB_EXIT} = 0;
	local $ENV{STUB_SLEEP} = 60;
	local $App::FileSync::Process::GRACE_SECONDS = 0.2;
	my $hung = App::FileSync::Transport::SSH->new(%good);
	readline($hung->reader);
	is($hung->close, 0, 'an ssh that has to be stopped: close returns 0');
	covered('SSH::close/killed');
};

subtest 'Transport::SSH::valid_server and valid_program' => sub {
	my $server = \&App::FileSync::Transport::SSH::valid_server;
	my $program = \&App::FileSync::Transport::SSH::valid_program;

	for my $ok ('host', 'me@host', 'me@host.example.org', 'a', 'u_1@h-2', 'me@[2001:db8::1]', '10.0.0.1') {
		is((keeps_globals('valid_server', sub { $server->($ok) }))[0], 1, "server '$ok'");
	}
	covered('SSH::valid_server/1');
	for my $bad ('-oProxyCommand=x', 'me@-host', '-me@host', 'host-', 'a b', "host\n", 'me@[zz]', '', undef, 'me@', '@host') {
		is($server->($bad), 0, 'not a server: ' . ($bad // 'undef'));
	}
	covered('SSH::valid_server/0');

	for my $ok ('filesync-server', '/usr/local/bin/filesync-server', 'bin/x.pl', './run', '_x') {
		is((keeps_globals('valid_program', sub { $program->($ok) }))[0], 1, "program '$ok'");
	}
	covered('SSH::valid_program/1');
	for my $bad ('-x', 'a b', 'x;rm', '$(x)', "x\n", '', undef, 'x|y') {
		is($program->($bad), 0, 'not a program: ' . ($bad // 'undef'));
	}
	covered('SSH::valid_program/0');
};

# ============================================================================
# App::FileSync::Trash
# ============================================================================

Readonly my %TRASH => (
	day_one    => 1_792_627_200 + 3600,	# 2026-10-22 01:00 UTC
	day_two    => 1_792_627_200 + 86_400 + 3600,	# 2026-10-23
	bucket_one => '2026/10/22',
	date_one   => '2026-10-22',
	date_two   => '2026-10-23',
	days       => 30,
);

# A fifo, for the "not a regular file" refusals, or undef where there are none.
sub make_fifo {
	my ($path) = @_;

	require POSIX;
	return ($^O ne $CONFIG{win32} && POSIX::mkfifo($path, oct('600'))) ? $path : undef;
}

subtest 'Trash::move_to_trash' => sub {
	my $base = tempdir(DIR => $SCRATCH);
	my $trash = File::Spec->catdir($base, 'trash');
	my $tree = make_tree(File::Spec->catdir($base, 'tree'), 'notes/a.txt' => 'one', 'dir/inner/x' => 'x');
	my $src = File::Spec->catfile($tree, 'notes', 'a.txt');
	my $move = sub { App::FileSync::Trash::move_to_trash(root => $trash, epoch => $TRASH{day_one}, @_) };

	my ($moved) = keeps_globals('move_to_trash', sub { $move->(src => $src, rel => 'notes/a.txt') });
	is($moved, File::Spec->catfile($trash, split(m{/}, $TRASH{bucket_one}), 'notes', 'a.txt'), "into the epoch's UTC day bucket, keeping rel");
	ok(!-e $src, 'the original has gone');
	is(read_text($moved), 'one', 'with its contents');
	returns_ok($moved, { type => 'string', min => 1 }, 'a path');
	covered('Trash::move_to_trash/file');

	write_atomic($src, 'two');
	my $second = $move->(src => $src, rel => 'notes/a.txt');
	write_atomic($src, 'three');
	my $third = $move->(src => $src, rel => 'notes/a.txt');
	is($second, "$moved.1", 'a second deletion that day: .1');
	is($third, "$moved.2", 'a third: .2');
	covered('Trash::move_to_trash/suffix');

	my $dir = File::Spec->catdir($tree, 'dir');
	my $dir_moved = $move->(src => $dir, rel => 'dir');
	ok(-f File::Spec->catfile($dir_moved, 'inner', 'x'), 'a directory moves with its contents');
	ok(!-e $dir, '... and the original has gone');
	covered('Trash::move_to_trash/directory');

	# Another filesystem: the rename reports EXDEV and the tree is copied.
	my $cross = make_tree(File::Spec->catdir($base, 'cross'), 'sub/f' => 'data');
	my $f = File::Spec->catfile($cross, 'sub', 'f');
	utime $CONFIG{whole_mtime}, $CONFIG{whole_mtime}, $f;
	chmod $CONFIG{file_mode}, $f;
	SKIP: {
		skip 'no symlinks on Windows', 0 if $^O eq $CONFIG{win32};
		symlink 'f', File::Spec->catfile($cross, 'sub', 'link');
	}
	{
		require Errno;
		my $guard = mock_scoped 'App::FileSync::Trash::_rename_dir' => sub { $! = Errno::EXDEV(); return 0 };
		my $copied = $move->(src => $cross, rel => 'cross');
		my $copy = File::Spec->catfile($copied, 'sub', 'f');
		is(read_text($copy), 'data', 'across filesystems the tree is copied');
		is((stat $copy)[9], $CONFIG{whole_mtime}, '... keeping mtimes');
		SKIP: {
			skip 'no modes or symlinks on Windows', 2 if $^O eq $CONFIG{win32};
			is((stat $copy)[2] & $CONFIG{mode_mask}, $CONFIG{file_mode}, '... modes');
			is(readlink(File::Spec->catfile($copied, 'sub', 'link')), 'f', '... and symlinks');
		}
		ok(!-e $cross, '... and the original removed');
		covered('Trash::move_to_trash/cross_device');

		my $undo = make_tree(File::Spec->catdir($base, 'undo'), 'a' => 'a', 'b' => 'b');
		my $copies = 0;
		my $real = \&App::FileSync::Trash::copy_preserving;
		my $copy_guard = mock_scoped 'App::FileSync::Trash::copy_preserving' => sub {
			die "No space left on device\n" if $copies++;
			return $real->(@_);
		};
		my $error = error_of(sub { $move->(src => $undo, rel => 'undo') });
		like($error, qr/\ACannot move \Q$undo\E to \S+: No space left on device\z/, 'a failed copy is trash.move');
		ok(-f File::Spec->catfile($undo, 'a') && -f File::Spec->catfile($undo, 'b'), '... leaving the source where it was');
		ok(!-e File::Spec->catdir($trash, split(m{/}, $TRASH{bucket_one}), 'undo'), '... and undoing the partial copy');
		covered('Trash::move_to_trash/undone');
	}

	my $missing = File::Spec->catfile($tree, 'missing');
	like(error_of(sub { $move->(src => $missing, rel => 'missing') }), qr/\ACannot move \Q$missing\E to \S+: \S/, 'trash.move');
	covered('Trash::move_to_trash/trash.move');

	my $blocker = File::Spec->catfile($base, 'blocker');
	write_atomic($blocker, '');
	like(error_of(sub { App::FileSync::Trash::move_to_trash(src => $src, rel => 'x/y', root => $blocker) }),
		qr/\ACannot create directory \S+: \S/, 'io.mkdir');
	covered('Trash::move_to_trash/io.mkdir');

	is(error_of(sub { $move->(src => $src, rel => '../escape') }), "Unsafe path '../escape': parent path component", 'path.unsafe');
	is(error_of(sub { $move->(src => $src, rel => '/abs') }), "Unsafe path '/abs': absolute path", 'an absolute rel');
	covered('Trash::move_to_trash/path.unsafe');
};

subtest 'Trash::versions, date_of and version_info' => sub {
	my $trash = File::Spec->catdir(tempdir(DIR => $SCRATCH), 'trash');
	my $tree = tempdir(DIR => $SCRATCH);
	my $src = File::Spec->catfile($tree, 'r.txt');
	my @stored;
	for my $epoch ($TRASH{day_one}, $TRASH{day_one}, $TRASH{day_two}) {
		write_atomic($src, "at $epoch");
		push @stored, App::FileSync::Trash::move_to_trash(src => $src, rel => 'docs/r.txt', root => $trash, epoch => $epoch);
	}

	my ($versions) = keeps_globals('versions', sub { App::FileSync::Trash::versions(root => $trash, rel => 'docs/r.txt') });
	is_deeply($versions, [ $stored[2], $stored[1], $stored[0] ], 'newest first: by day, then .1 before the first deletion');
	returns_ok($versions, { type => 'arrayref' }, 'an arrayref');
	covered('Trash::versions/newest_first');

	is_deeply(App::FileSync::Trash::versions(root => $trash, rel => 'docs/other.txt'), [], 'a path never trashed: empty');
	is_deeply(App::FileSync::Trash::versions(root => File::Spec->catdir($trash, 'none'), rel => 'x'), [], 'no trash at all: empty');
	is_deeply(App::FileSync::Trash::versions(rel => 'x'), [], 'no root: empty');
	covered('Trash::versions/none');
	is(error_of(sub { App::FileSync::Trash::versions(root => $trash) }), "Trash::versions: 'rel' is required", 'args.missing');
	covered('Trash::versions/args.missing');
	is(error_of(sub { App::FileSync::Trash::versions(root => $trash, rel => 'a/../../etc') }),
		"Unsafe path 'a/../../etc': parent path component", 'path.unsafe');
	covered('Trash::versions/path.unsafe');

	my ($date) = keeps_globals('date_of', sub { App::FileSync::Trash::date_of($stored[0]) });
	is($date, $TRASH{date_one}, 'date_of: the day bucket');
	is(App::FileSync::Trash::date_of('C:\\trash\\2026\\10\\23\\r.txt'), $TRASH{date_two}, 'backslashes are understood');
	returns_ok($date, { type => 'string', matches => qr/\A\d{4}-\d{2}-\d{2}\z/ }, 'YYYY-MM-DD');
	covered('Trash::date_of/date');
	is(App::FileSync::Trash::date_of('/not/a/bucket'), undef, 'outside a bucket: undef');
	is(App::FileSync::Trash::date_of(undef), undef, 'undef: undef');
	covered('Trash::date_of/undef');

	my ($info) = keeps_globals('version_info', sub { App::FileSync::Trash::version_info($stored[2]) });
	is_deeply($info, { path => $stored[2], date => $TRASH{date_two}, size => length("at $TRASH{day_two}"),
		mtime => (Time::HiRes::stat($stored[2]))[9] }, 'path, date, size and mtime');
	covered('Trash::version_info/info');
	unlink $stored[2];
	is_deeply(App::FileSync::Trash::version_info($stored[2]), { path => $stored[2], date => $TRASH{date_two}, size => undef, mtime => undef },
		'a version that has gone: no size or mtime');
	covered('Trash::version_info/gone');
};

subtest 'Trash::prune' => sub {
	my $trash = File::Spec->catdir(tempdir(DIR => $SCRATCH), 'trash');
	my $old = File::Spec->catdir($trash, '2026', '01', '01');
	my $new = File::Spec->catdir($trash, '2026', '10', '22');
	write_atomic(File::Spec->catfile($_, 'f'), 'x') for $old, $new;
	make_path(File::Spec->catdir($trash, 'not-a-year'));
	my $now = $TRASH{day_one};

	my ($dry) = keeps_globals('prune', sub { App::FileSync::Trash::prune(root => $trash, now => $now, dry_run => 1) });
	is_deeply($dry, [ $old ], 'dry run: what would go');
	ok(-d $old, '... and nothing goes');
	covered('Trash::prune/dry_run');

	is_deeply(App::FileSync::Trash::prune(root => $trash, now => $now), [ $old ], 'buckets older than 30 days are removed');
	ok(!-e $old && -d $new, '... only those');
	ok(-d File::Spec->catdir($trash, 'not-a-year'), 'other names are left alone');
	is_deeply(App::FileSync::Trash::prune(root => $trash, now => $now + 365 * 86_400, days => 400), [], 'a longer retention keeps it');
	returns_ok($dry, { type => 'arrayref' }, 'an arrayref');
	covered('Trash::prune/removed');

	is_deeply(App::FileSync::Trash::prune(root => $trash, now => $now * 2, days => 0), [], 'days 0 disables pruning');
	is_deeply(App::FileSync::Trash::prune(root => $trash, now => $now * 2, days => -1), [], 'negative days too');
	is_deeply(App::FileSync::Trash::prune(root => File::Spec->catdir($trash, 'missing')), [], 'a missing root: nothing');
	is_deeply(App::FileSync::Trash::prune(), [], 'no root: nothing');
	ok(-d $new, 'nothing was removed');
	covered('Trash::prune/disabled');

	SKIP: {
		skip_states('permissions are not enforced here', 2, 'Trash::prune/unremovable') unless $CAN_DENY;
		my $month = File::Spec->catdir($trash, '2026', '10');
		chmod $CONFIG{read_only}, $month;
		is_deeply(App::FileSync::Trash::prune(root => $trash, now => $now + 100 * 86_400), [], 'a bucket that cannot be removed is not reported');
		ok(-d $new, '... and is left');
		chmod $CONFIG{writable}, $month;
		covered('Trash::prune/unremovable');
	}
};

subtest 'Trash::restore' => sub {
	my $base = tempdir(DIR => $SCRATCH);
	my $trash = File::Spec->catdir($base, 'trash');
	my $tree = make_tree(File::Spec->catdir($base, 'tree'), 'f.txt' => 'file', 'd/g' => 'g', 'd/e/h' => 'h');
	utime $CONFIG{whole_mtime}, $CONFIG{whole_mtime}, File::Spec->catfile($tree, 'f.txt');
	my $file = App::FileSync::Trash::move_to_trash(src => File::Spec->catfile($tree, 'f.txt'), rel => 'f.txt', root => $trash);
	my $dir = App::FileSync::Trash::move_to_trash(src => File::Spec->catdir($tree, 'd'), rel => 'd', root => $trash);

	my $to = File::Spec->catfile($base, 'out', 'f.txt');
	my ($got) = keeps_globals('restore', sub { App::FileSync::Trash::restore(src => $file, to => $to) });
	is($got, $to, 'returns the destination');
	is(read_text($to), 'file', 'the file is copied out');
	is((stat $to)[9], $CONFIG{whole_mtime}, '... with its mtime');
	ok(-f $file, 'the trash entry is left in place');
	my $again = File::Spec->catfile($base, 'out', 'again.txt');
	App::FileSync::Trash::restore(src => $file, to => $again);
	is(read_text($again), 'file', 'so it can be restored twice');
	covered('Trash::restore/file');

	my $dir_to = File::Spec->catdir($base, 'out', 'd');
	App::FileSync::Trash::restore(src => $dir, to => $dir_to);
	is(read_text(File::Spec->catfile($dir_to, 'e', 'h')), 'h', 'a directory tree is copied out');
	covered('Trash::restore/directory');

	my $gone = File::Spec->catfile($trash, 'gone');
	is(error_of(sub { App::FileSync::Trash::restore(src => $gone, to => $to . '.x') }), "Trash: $gone is not there", 'trash.missing');
	covered('Trash::restore/trash.missing');
	is(error_of(sub { App::FileSync::Trash::restore(src => $file, to => $to) }), "Trash: refusing to overwrite $to", 'trash.exists');
	covered('Trash::restore/trash.exists');

	SKIP: {
		my $fifo = make_fifo(File::Spec->catfile($dir, 'fifo'));
		skip_states('no fifos here', 1, 'Trash::restore/trash.not_regular') unless $fifo;
		is(error_of(sub { App::FileSync::Trash::restore(src => $dir, to => File::Spec->catdir($base, 'out', 'd2')) }),
			"Trash: $fifo is not a regular file", 'trash.not_regular');
		covered('Trash::restore/trash.not_regular');
		unlink $fifo;
	}

	{
		my $real = \&Time::HiRes::lstat;
		my $guard = mock_scoped 'Time::HiRes::lstat' => sub {
			if ($_[0] =~ /\bg\z/) { $! = ENOENT; return }
			return $real->($_[0]);
		};
		my $enoent = do { local $! = ENOENT; "$!" };
		my $g = File::Spec->catfile($dir, 'g');
		is(error_of(sub { App::FileSync::Trash::restore(src => $dir, to => File::Spec->catdir($base, 'out', 'd3')) }),
			"Trash: cannot stat $g: $enoent", 'trash.cannot_stat');
		covered('Trash::restore/trash.cannot_stat');
	}

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Trash::restore/io.copy') unless $CAN_DENY;
		chmod 0, $file;
		my $target = File::Spec->catfile($base, 'out', 'denied.txt');
		like(error_of(sub { App::FileSync::Trash::restore(src => $file, to => $target) }), qr/\ACannot copy \Q$file\E to \Q$target\E: \S/, 'io.copy');
		covered('Trash::restore/io.copy');
		chmod $CONFIG{file_mode}, $file;
	}
};

# ============================================================================
# App::FileSync::Snapshot
# ============================================================================

Readonly my %SNAP => (
	day     => '2026-10-22',
	later   => '2026-10-23',
	latest  => '2026-10-24',
	dir     => '.filesync-snapshots',
	marker  => '.filesync-root',
);

subtest 'Snapshot::snapshot_root, date_for_epoch, is_date and default_mode' => sub {
	my ($root) = keeps_globals('snapshot_root', sub { App::FileSync::Snapshot::snapshot_root('/replica') });
	is($root, File::Spec->catdir('/replica', $SNAP{dir}), 'ROOT/.filesync-snapshots');
	covered('Snapshot::snapshot_root/path');
	is(error_of(sub { App::FileSync::Snapshot::snapshot_root('') }), 'Snapshot: no sync root given', 'snapshot.no_root');
	is(error_of(sub { App::FileSync::Snapshot::snapshot_root(undef) }), 'Snapshot: no sync root given', '... for undef too');
	covered('Snapshot::snapshot_root/snapshot.no_root');

	is(App::FileSync::Snapshot::date_for_epoch($CONFIG{day_epoch} + 86_399), $SNAP{day}, 'date_for_epoch: the UTC day');
	like(App::FileSync::Snapshot::date_for_epoch(), qr/\A\d{4}-\d{2}-\d{2}\z/, '... today by default');
	covered('Snapshot::date_for_epoch/date');

	is(App::FileSync::Snapshot::is_date($SNAP{day}), 1, 'is_date: YYYY-MM-DD');
	covered('Snapshot::is_date/1');
	is(App::FileSync::Snapshot::is_date($_), 0, 'is_date: not ' . ($_ // 'undef')) for '2026-1-22', '20261022', "$SNAP{day}\n", undef;
	covered('Snapshot::is_date/0');

	is(App::FileSync::Snapshot::default_mode(), $^O eq $CONFIG{win32} ? 'copy' : 'hardlink', 'hardlink, or copy on Windows');
	covered('Snapshot::default_mode/mode');
};

subtest 'Snapshot::create' => sub {
	my $root = make_tree(tempdir(DIR => $SCRATCH), 'a.txt' => 'alpha', 'sub/b.txt' => 'bravo', $SNAP{marker} => '',
		"$CONFIG{temp_prefix}x" => 'partial');

	my ($made) = keeps_globals('create', sub { App::FileSync::Snapshot::create(root => $root, date => $SNAP{day}) });
	my $path = File::Spec->catdir($root, $SNAP{dir}, $SNAP{day});
	is_deeply($made, { date => $SNAP{day}, path => $path, created => 1, files => 2, bytes => 10,
		linked => ($^O eq $CONFIG{win32} ? 0 : 2), copied => ($^O eq $CONFIG{win32} ? 2 : 0), mode => App::FileSync::Snapshot::default_mode() },
		'date, path, created and the counts');
	is(read_text(File::Spec->catfile($path, 'sub', 'b.txt')), 'bravo', 'the tree is in the snapshot');
	ok(!-e File::Spec->catfile($path, $SNAP{marker}), 'the root marker is left out');
	ok(!-e File::Spec->catfile($path, "$CONFIG{temp_prefix}x"), 'so are temporary files');
	ok(!-e File::Spec->catdir($path, $SNAP{dir}), 'and the snapshots themselves');
	SKIP: {
		skip 'no hard links on Windows', 1 if $^O eq $CONFIG{win32};
		is((stat File::Spec->catfile($path, 'a.txt'))[1], (stat File::Spec->catfile($root, 'a.txt'))[1], 'hard links share storage');
	}
	returns_ok($made, { type => 'hashref' }, 'a hashref');
	covered('Snapshot::create/created');

	write_atomic(File::Spec->catfile($root, 'a.txt'), 'changed');
	my $same_day = App::FileSync::Snapshot::create(root => $root, date => $SNAP{day});
	is_deeply($same_day, { date => $SNAP{day}, path => $path, created => 0, files => 0, bytes => 0, mode => App::FileSync::Snapshot::default_mode() },
		'a day is never overwritten');
	is(read_text(File::Spec->catfile($path, 'a.txt')), 'alpha', '... the first snapshot of the day is kept');
	covered('Snapshot::create/exists');

	my $copy = App::FileSync::Snapshot::create(root => $root, now => $CONFIG{day_epoch} + 86_400, mode => 'copy');
	is($copy->{date}, $SNAP{later}, 'the date comes from now');
	is_deeply([ @{$copy}{qw(linked copied)} ], [ 0, 2 ], 'copy mode copies');
	isnt((stat File::Spec->catfile($copy->{path}, 'sub', 'b.txt'))[1], (stat File::Spec->catfile($root, 'sub', 'b.txt'))[1], '... into new files');
	covered('Snapshot::create/copy');

	my $file = File::Spec->catfile($root, 'a.txt');
	is(error_of(sub { App::FileSync::Snapshot::create(root => $file) }), "Snapshot: $file is not a directory", 'snapshot.not_dir');
	covered('Snapshot::create/snapshot.not_dir');
	is(error_of(sub { App::FileSync::Snapshot::create(root => $root, date => '22/10/2026') }),
		"Snapshot: bad date '22/10/2026' (want YYYY-MM-DD)", 'snapshot.bad_date');
	covered('Snapshot::create/snapshot.bad_date');
	is(error_of(sub { App::FileSync::Snapshot::create(root => $root, mode => 'symlink') }),
		"Snapshot: bad mode 'symlink' (want hardlink or copy)", 'snapshot.bad_mode');
	covered('Snapshot::create/snapshot.bad_mode');

	{
		# Another run makes the same day while this one builds it, so the
		# rename into place finds a non-empty directory there.
		my $real = \&App::FileSync::Snapshot::_mirror;
		my $guard = mock_scoped 'App::FileSync::Snapshot::_mirror' => sub {
			make_path(File::Spec->catdir($root, $SNAP{dir}, $SNAP{latest}, 'other-run'));
			return $real->(@_);
		};
		my $target = File::Spec->catdir($root, $SNAP{dir}, $SNAP{latest});
		like(error_of(sub { App::FileSync::Snapshot::create(root => $root, date => $SNAP{latest}) }),
			qr/\ASnapshot: cannot create \Q$target\E: \S/, 'snapshot.failed');
		is_deeply([ grep { /\A\.tmp-/ } @{ list_dir(File::Spec->catdir($root, $SNAP{dir})) } ], [], '... and the temporary directory is removed');
		covered('Snapshot::create/snapshot.failed');
	}

	SKIP: {
		skip_states('permissions are not enforced here', 2, 'Snapshot::create/snapshot.read', 'Snapshot::create/io.copy') unless $CAN_DENY;
		my $locked = File::Spec->catdir($root, 'locked');
		make_path($locked);
		chmod 0, $locked;
		like(error_of(sub { App::FileSync::Snapshot::create(root => $root, date => '2026-11-01') }),
			qr/\ASnapshot: cannot read \Q$locked\E: \S/, 'snapshot.read');
		covered('Snapshot::create/snapshot.read');
		chmod $CONFIG{writable}, $locked;

		my $secret = File::Spec->catfile($root, 'secret');
		write_atomic($secret, 'x');
		chmod 0, $secret;
		like(error_of(sub { App::FileSync::Snapshot::create(root => $root, date => '2026-11-02', mode => 'copy') }),
			qr/\ACannot copy \Q$secret\E to \S+: \S/, 'io.copy');
		covered('Snapshot::create/io.copy');
		unlink $secret;
	}
};

subtest 'Snapshot::list and prune' => sub {
	my $root = make_tree(tempdir(DIR => $SCRATCH), 'a' => 'aaa', 'd/b' => 'bb');
	is_deeply(App::FileSync::Snapshot::list(root => $root), [], 'no snapshots yet: empty');
	covered('Snapshot::list/none');
	App::FileSync::Snapshot::create(root => $root, date => $_) for $SNAP{day}, $SNAP{later}, $SNAP{latest};
	make_path(File::Spec->catdir($root, $SNAP{dir}, 'not-a-date'));

	my ($list) = keeps_globals('list', sub { App::FileSync::Snapshot::list(root => $root) });
	is_deeply([ map { $_->{date} } @{$list} ], [ $SNAP{latest}, $SNAP{later}, $SNAP{day} ], 'newest first, dates only');
	is_deeply($list->[0], { date => $SNAP{latest}, path => File::Spec->catdir($root, $SNAP{dir}, $SNAP{latest}), files => 2, bytes => 5 },
		'date, path, files and bytes');
	returns_ok($list, { type => 'arrayref' }, 'an arrayref');
	covered('Snapshot::list/snapshots');

	my ($dry) = keeps_globals('prune', sub { App::FileSync::Snapshot::prune(root => $root, keep => 1, dry_run => 1) });
	is_deeply($dry, { removed => [ $SNAP{later}, $SNAP{day} ], kept => [ $SNAP{latest} ] }, 'dry run: what would go');
	is(scalar @{ App::FileSync::Snapshot::list(root => $root) }, 3, '... nothing goes');
	covered('Snapshot::prune/dry_run');

	is_deeply(App::FileSync::Snapshot::prune(root => $root), { removed => [], kept => [ $SNAP{latest}, $SNAP{later}, $SNAP{day} ] },
		'no keep: everything is kept');
	is_deeply(App::FileSync::Snapshot::prune(root => $root, keep => 0)->{removed}, [], 'keep 0 keeps everything');
	is_deeply(App::FileSync::Snapshot::prune(root => $root, keep => 5)->{removed}, [], 'keep more than there are');
	covered('Snapshot::prune/kept');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Snapshot::prune/snapshot.remove') unless $CAN_DENY;
		# remove_tree makes a read-only directory writable before emptying it,
		# but never changes the parent of what it removes: a read-only
		# snapshots directory keeps the day.
		my $inner = File::Spec->catdir($root, $SNAP{dir});
		chmod $CONFIG{read_only}, $inner;
		like(error_of(sub { App::FileSync::Snapshot::prune(root => $root, keep => 2) }),
			qr/\ASnapshot: cannot remove \S+\Q$SNAP{day}\E \(.+\)\z/, 'snapshot.remove');
		covered('Snapshot::prune/snapshot.remove');
		chmod $CONFIG{writable}, $inner;
	}

	my $pruned = App::FileSync::Snapshot::prune(root => $root, keep => 2);
	is_deeply($pruned, { removed => [ $SNAP{day} ], kept => [ $SNAP{latest}, $SNAP{later} ] }, 'the oldest goes');
	ok(!-e File::Spec->catdir($root, $SNAP{dir}, $SNAP{day}), '... from disk');
	returns_ok($pruned, { type => 'hashref', schema => { removed => { type => 'arrayref' }, kept => { type => 'arrayref' } } }, 'removed and kept');
	covered('Snapshot::prune/pruned');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Snapshot::list/snapshot.read') unless $CAN_DENY;
		my $dir = File::Spec->catdir($root, $SNAP{dir});
		chmod 0, $dir;
		like(error_of(sub { App::FileSync::Snapshot::list(root => $root) }), qr/\ASnapshot: cannot read \Q$dir\E: \S/, 'snapshot.read');
		covered('Snapshot::list/snapshot.read');
		chmod $CONFIG{writable}, $dir;
	}
};

subtest 'Snapshot::restore' => sub {
	my $root = make_tree(tempdir(DIR => $SCRATCH), 'a.txt' => 'alpha', 'd/b.txt' => 'bravo', 'd/e/c.txt' => 'charlie');
	App::FileSync::Snapshot::create(root => $root, date => $SNAP{day}, mode => 'copy');
	my $from = File::Spec->catdir($root, $SNAP{dir}, $SNAP{day});
	my $out = tempdir(DIR => $SCRATCH);
	my $restore = sub { App::FileSync::Snapshot::restore(root => $root, date => $SNAP{day}, @_) };

	my ($whole) = keeps_globals('restore', sub { $restore->(to => File::Spec->catdir($out, 'whole')) });
	is_deeply($whole, { date => $SNAP{day}, from => $from, to => File::Spec->catdir($out, 'whole'), files => 3, bytes => 17, paths => [ 'a.txt', 'd' ] },
		'date, from, to, files, bytes and the paths');
	is(read_text(File::Spec->catfile($out, 'whole', 'd', 'e', 'c.txt')), 'charlie', 'the whole tree, into a created directory');
	returns_ok($whole, { type => 'hashref' }, 'a hashref');
	covered('Snapshot::restore/whole');

	my $some = $restore->(to => File::Spec->catdir($out, 'some'), paths => [ 'd/e' ]);
	is_deeply([ @{$some}{qw(files paths)} ], [ 1, [ 'd/e' ] ], 'only the paths asked for');
	ok(-f File::Spec->catfile($out, 'some', 'd', 'e', 'c.txt') && !-e File::Spec->catfile($out, 'some', 'a.txt'), '... and nothing else');
	covered('Snapshot::restore/paths');

	my $dry = $restore->(to => File::Spec->catdir($out, 'dry'), dry_run => 1);
	is($dry->{files}, 3, 'dry run counts');
	is_deeply(list_dir(File::Spec->catdir($out, 'dry')), [], '... but writes nothing');
	covered('Snapshot::restore/dry_run');

	my $roll = File::Spec->catdir($out, 'roll');
	write_atomic(File::Spec->catfile($roll, 'a.txt'), 'newer');
	make_path(File::Spec->catdir($roll, 'd', 'b.txt', 'was-a-dir'));
	$restore->(to => $roll);
	is(read_text(File::Spec->catfile($roll, 'a.txt')), 'alpha', 'an existing file is replaced');
	is(read_text(File::Spec->catfile($roll, 'd', 'b.txt')), 'bravo', 'so is a directory in the way');
	covered('Snapshot::restore/replaced');

	is(error_of(sub { App::FileSync::Snapshot::restore(root => $root, to => $out) }), 'Snapshot: --date is required', 'snapshot.need_date');
	covered('Snapshot::restore/snapshot.need_date');
	is(error_of(sub { App::FileSync::Snapshot::restore(root => $root, date => 'today', to => $out) }),
		"Snapshot: bad date 'today' (want YYYY-MM-DD)", 'snapshot.bad_date');
	covered('Snapshot::restore/snapshot.bad_date');
	is(error_of(sub { App::FileSync::Snapshot::restore(root => $root, date => $SNAP{later}, to => $out) }),
		"Snapshot: no snapshot for $SNAP{later} under " . File::Spec->catdir($root, $SNAP{dir}), 'snapshot.none');
	covered('Snapshot::restore/snapshot.none');
	is(error_of(sub { $restore->() }), 'Snapshot: no destination given', 'snapshot.need_to');
	covered('Snapshot::restore/snapshot.need_to');

	my $plain = File::Spec->catfile($out, 'plain');
	write_atomic($plain, '');
	like(error_of(sub { $restore->(to => $plain) }), qr/\A(?:Snapshot: destination \Q$plain\E is not a directory|Cannot create directory \Q$plain\E: .+)\z/,
		'snapshot.to_not_dir');
	{
		# ensure_dir may refuse first; force the documented check itself.
		my $guard = mock_scoped 'App::FileSync::Snapshot::ensure_dir' => sub { $_[0] };
		is(error_of(sub { $restore->(to => $plain) }), "Snapshot: destination $plain is not a directory", 'snapshot.to_not_dir, exactly');
	}
	covered('Snapshot::restore/snapshot.to_not_dir');

	is(error_of(sub { $restore->(to => $out, paths => [ '../x' ]) }), "Unsafe snapshot path '../x': parent path component", 'snapshot.unsafe');
	covered('Snapshot::restore/snapshot.unsafe');
	is(error_of(sub { $restore->(to => $out, paths => [ 'nope' ]) }), "Snapshot $SNAP{day} has no path 'nope'", 'snapshot.no_path');
	covered('Snapshot::restore/snapshot.no_path');

	SKIP: {
		my $fifo = make_fifo(File::Spec->catfile($from, 'fifo'));
		skip_states('no fifos here', 1, 'Snapshot::restore/snapshot.not_regular') unless $fifo;
		is(error_of(sub { $restore->(to => $out, paths => [ 'fifo' ]) }), "Snapshot: $fifo is not a regular file", 'snapshot.not_regular');
		covered('Snapshot::restore/snapshot.not_regular');
		unlink $fifo;
	}

	{
		my $real = \&Time::HiRes::lstat;
		my $guard = mock_scoped 'Time::HiRes::lstat' => sub {
			if ($_[0] =~ /b\.txt\z/) { $! = ENOENT; return }
			return $real->($_[0]);
		};
		my $enoent = do { local $! = ENOENT; "$!" };
		my $b = File::Spec->catfile($from, 'd', 'b.txt');
		is(error_of(sub { $restore->(to => File::Spec->catdir($out, 'stat'), paths => [ 'd' ]) }), "Snapshot: cannot stat $b: $enoent",
			'snapshot.cannot_stat');
		covered('Snapshot::restore/snapshot.cannot_stat');
	}

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Snapshot::restore/snapshot.replace') unless $CAN_DENY;
		my $locked = File::Spec->catdir($out, 'locked');
		write_atomic(File::Spec->catfile($locked, 'a.txt'), 'keep');
		chmod $CONFIG{read_only}, $locked;
		my $target = File::Spec->catfile($locked, 'a.txt');
		is(error_of(sub { $restore->(to => $locked, paths => [ 'a.txt' ]) }), "Snapshot: cannot replace $target", 'snapshot.replace');
		covered('Snapshot::restore/snapshot.replace');
		chmod $CONFIG{writable}, $locked;
	}
};

# ============================================================================
# App::FileSync::Store
# ============================================================================

# new_store(%extra): a repo with a master directory under a fresh root.
sub new_store {
	my (%extra) = @_;

	my $root = tempdir(DIR => $SCRATCH);
	App::FileSync::Config::save_repo($root, 'docs', App::FileSync::Config::default_repo_config('docs'));
	make_path(File::Spec->catdir($root, 'master', 'docs'));
	return App::FileSync::Store->new(root => $root, repo => 'docs', %extra);
}

subtest 'Store::new and its accessors' => sub {
	my ($store) = keeps_globals('Store->new', sub { new_store() });
	isa_ok($store, 'App::FileSync::Store');
	is($store->config->{name}, 'docs', 'the config is read from disk');
	my $given = App::FileSync::Store->new(root => $store->root, repo => 'docs', config => { name => 'given', ignore => [] });
	is($given->config->{name}, 'given', 'a config passed in is used instead');
	covered('Store::new/object');

	my $root = $store->root;
	my $meta = App::FileSync::Config::repo_meta_dir($root, 'docs');
	my $month = POSIX::strftime('%Y-%m', gmtime);
	is($store->repo, 'docs', 'repo');
	is($store->master_dir, File::Spec->catdir($root, 'master', 'docs'), 'master_dir: ROOT/master/REPO');
	is($store->meta_dir, $meta, 'meta_dir');
	is($store->index_path, File::Spec->catfile($meta, 'master.json'), 'index_path: master.json');
	is($store->trash_dir, File::Spec->catdir($meta, 'trash'), 'trash_dir');
	is($store->lock_path, File::Spec->catfile($meta, 'locks', 'repo.lock'), 'lock_path');
	is($store->journal_path, File::Spec->catfile($meta, 'journal', "$month.jsonl"), "journal_path: this month's, UTC");
	keeps_globals('accessors', sub { map { $store->$_ } qw(root repo config master_dir meta_dir index_path trash_dir lock_path journal_path) });
	covered('Store::paths/accessors');

	is(error_of(sub { App::FileSync::Store->new(repo => 'docs') }), "Store->new: 'root' is required", 'args.missing');
	covered('Store::new/args.missing');
	is(error_of(sub { App::FileSync::Store->new(root => $root, repo => '../x') }), "Store: bad repo name '../x'", 'store.bad_repo');
	covered('Store::new/store.bad_repo');
	is(error_of(sub { App::FileSync::Store->new(root => $root, repo => 'other') }),
		"No such repo 'other' under $root (run filesync-admin repo create)", 'config.no_repo');
	covered('Store::new/config.no_repo');
};

subtest 'Store::base_path and the index' => sub {
	my $store = new_store();

	my ($path) = keeps_globals('base_path', sub { $store->base_path('laptop-1') });
	is($path, File::Spec->catfile($store->meta_dir, 'clients', 'laptop-1.json'), 'META/clients/CLIENT.json');
	covered('Store::base_path/path');
	is(error_of(sub { $store->base_path('../x') }), "Store: bad client id '../x'", 'store.bad_client');
	is(error_of(sub { $store->load_base('a b') }), "Store: bad client id 'a b'", '... from load_base too');
	covered('Store::base_path/store.bad_client');

	is_deeply($store->load_index, {}, 'no index yet: empty');
	is_deeply($store->load_base('pc'), {}, 'no base yet: empty');
	write_atomic($store->index_path, '{"version":1}');
	is_deeply($store->load_index, {}, 'a file without entries: empty');
	covered('Store::index/empty');

	my %entries = ('a.txt' => { t => 'f', h => 'x' });
	is((keeps_globals('save_index', sub { $store->save_index(\%entries) }))[0], 1, 'save_index returns 1');
	is_deeply((keeps_globals('load_index', sub { $store->load_index }))[0], \%entries, 'load_index reads it back');
	is_deeply(json_decode(read_text($store->index_path)), { version => 1, entries => \%entries }, 'stored as { version, entries }');
	is($store->save_base('pc', { 'b' => { t => 'd' } }), 1, 'save_base returns 1');
	is_deeply($store->load_base('pc'), { 'b' => { t => 'd' } }, 'load_base reads it back');
	covered('Store::index/round_trip');

	write_atomic($store->index_path, '{broken');
	my $index = $store->index_path;
	like(error_of(sub { $store->load_index }), qr/\ACannot parse \Q$index\E: \S/, 'config.parse');
	covered('Store::index/config.parse');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Store::index/io.write') unless $CAN_DENY;
		chmod $CONFIG{read_only}, $store->meta_dir;
		like(error_of(sub { $store->save_index({}) }), qr/\ACannot create a temporary file in \S+: \S/, 'a failed write is raised');
		chmod $CONFIG{writable}, $store->meta_dir;
		covered('Store::index/io.write');
	}
};

subtest 'Store::acquire_lock' => sub {
	my $store = new_store();

	my ($lock) = keeps_globals('acquire_lock', sub { $store->acquire_lock });
	ok(defined Scalar::Util::openhandle($lock), 'a lock handle');
	ok(-f $store->lock_path, 'the lock file was created');
	covered('Store::acquire_lock/handle');
	is(App::FileSync::Store->new(root => $store->root, repo => 'docs')->acquire_lock, undef, 'another session: undef, without waiting');
	covered('Store::acquire_lock/undef');
	close $lock;

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Store::acquire_lock/io.append') unless $CAN_DENY;
		my $locks = File::Basename::dirname($store->lock_path);
		unlink $store->lock_path;
		chmod $CONFIG{read_only}, $locks;
		my $lock_path = $store->lock_path;
		like(error_of(sub { $store->acquire_lock }), qr/\ACannot append to \Q$lock_path\E: \S/, 'io.append');
		covered('Store::acquire_lock/io.append');
		chmod $CONFIG{writable}, $locks;
	}
};

subtest 'Store::abs_path, ensure_parent, temp_file and commit_temp' => sub {
	my $store = new_store();
	my $master = $store->master_dir;

	my ($abs) = keeps_globals('abs_path', sub { $store->abs_path('a/b/c.txt') });
	is($abs, File::Spec->catfile($master, 'a', 'b', 'c.txt'), 'under the master');
	covered('Store::abs_path/path');
	is(error_of(sub { $store->abs_path('../escape') }), "Unsafe path '../escape': parent path component", 'path.unsafe');
	is(error_of(sub { $store->ensure_parent('/abs') }), "Unsafe path '/abs': absolute path", '... from ensure_parent too');
	covered('Store::abs_path/path.unsafe');

	SKIP: {
		skip_states('no symlinks on Windows', 3, 'Store::abs_path/store.symlink') if $^O eq $CONFIG{win32};
		my $outside = tempdir(DIR => $SCRATCH);
		symlink $outside, File::Spec->catdir($master, 'link');
		my $link = File::Spec->catdir($master, 'link');
		is(error_of(sub { $store->abs_path('link/file') }), "Refusing to write through symlinked directory $link", 'store.symlink');
		is(error_of(sub { $store->temp_file('link/deeper/file') }), "Refusing to write through symlinked directory $link", '... at any depth');
		is_deeply(list_dir($outside), [], 'nothing was written outside the master');
		covered('Store::abs_path/store.symlink');
	}

	my ($parent) = keeps_globals('ensure_parent', sub { $store->ensure_parent('new/dir/file') });
	is($parent, File::Spec->catdir($master, 'new', 'dir'), 'ensure_parent returns the parent');
	ok(-d $parent, '... having created it');
	covered('Store::ensure_parent/directory');

	my ($pair) = keeps_globals('temp_file', sub { $store->temp_file('new/dir/file') });
	returns_ok($pair, { type => 'arrayref', min => 2, max => 2 }, 'temp_file: a [handle, path] pair');
	is(File::Basename::dirname($pair->[1]), $parent, '... beside the final path');
	print { $pair->[0] } 'contents';
	close $pair->[0];
	covered('Store::temp_file/pair');

	my ($written) = keeps_globals('commit_temp', sub { $store->commit_temp('new/dir/file', $pair->[1], $CONFIG{whole_mtime}) });
	is($written, File::Spec->catfile($parent, 'file'), 'commit_temp returns the path written');
	is(read_text($written), 'contents', '... with the contents');
	is((stat $written)[9], $CONFIG{whole_mtime}, '... and the mtime');
	covered('Store::commit_temp/path');

	make_path(File::Spec->catdir($master, 'full', 'child'));
	my $temp = $store->temp_file('x')->[1];
	my $full = File::Spec->catdir($master, 'full');
	is(error_of(sub { $store->commit_temp('full', $temp) }), "Cannot replace non-empty directory $full", 'commit_temp: io.replace_dir');
	covered('Store::commit_temp/io.replace_dir');

	write_atomic(File::Spec->catfile($master, 'blocker'), '');
	like(error_of(sub { $store->ensure_parent('blocker/x/y') }), qr/\ACannot create directory \S+: \S/, 'ensure_parent: io.mkdir');
	covered('Store::ensure_parent/io.mkdir');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Store::temp_file/io.temp') unless $CAN_DENY;
		my $locked = File::Spec->catdir($master, 'locked');
		make_path($locked);
		chmod $CONFIG{read_only}, $locked;
		like(error_of(sub { $store->temp_file('locked/f') }), qr/\ACannot create a temporary file in \Q$locked\E: \S/, 'temp_file: io.temp');
		covered('Store::temp_file/io.temp');
		chmod $CONFIG{writable}, $locked;
	}
};

subtest 'Store::walk_master, move_to_trash and housekeeping' => sub {
	my $store = new_store(config => { name => 'docs', ignore => [ '*.tmp' ], trash_days => 5 });
	my $master = $store->master_dir;
	write_atomic(File::Spec->catfile($master, $_), $_) for 'a.txt', 'x.tmp';

	my ($walk) = keeps_globals('walk_master', sub { $store->walk_master });
	is_deeply([ sort keys %{ $walk->{manifest} } ], [ 'a.txt' ], "the repo's ignore list is applied");
	ok(exists $walk->{$_}, "result has $_") for qw(manifest stats skipped unreadable);
	my $cache = { 'a.txt' => { %{ $walk->{manifest}{'a.txt'} }, h => 'cached' } };
	is($store->walk_master($cache)->{manifest}{'a.txt'}{h}, 'cached', 'a matching cache entry is reused');
	is($store->walk_master({})->{stats}{hashed}, 1, 'an empty cache forces a rehash');
	covered('Store::walk_master/result');

	my ($trashed) = keeps_globals('move_to_trash', sub { $store->move_to_trash('a.txt', $CONFIG{day_epoch}) });
	is($trashed, File::Spec->catfile($store->trash_dir, '2026', '10', '22', 'a.txt'), 'move_to_trash: where it went');
	ok(!-e File::Spec->catfile($master, 'a.txt'), '... out of the master');
	covered('Store::move_to_trash/path');
	is($store->move_to_trash('a.txt'), undef, 'not there: undef');
	covered('Store::move_to_trash/undef');

	is_deeply($store->prune_trash(dry_run => 1), [ File::Spec->catdir($store->trash_dir, '2026', '10', '22') ],
		"prune_trash uses the repo's trash_days");
	is_deeply($store->prune_trash(days => 0), [], 'a retention of 0 keeps the trash forever');
	covered('Store::prune_trash/forever');
	is_deeply((keeps_globals('prune_trash', sub { $store->prune_trash }))[0], [ File::Spec->catdir($store->trash_dir, '2026', '10', '22') ],
		'expired buckets are removed');
	covered('Store::prune_trash/removed');

	my $stale = File::Spec->catfile($master, 'sub', "$CONFIG{temp_prefix}old");
	write_atomic($stale, '');
	utime $CONFIG{whole_mtime}, $CONFIG{whole_mtime}, $stale;
	is((keeps_globals('clean_stale_temps', sub { $store->clean_stale_temps }))[0], 1, 'clean_stale_temps: the count removed');
	my $young = File::Spec->catfile($master, "$CONFIG{temp_prefix}young");
	write_atomic($young, '');
	is($store->clean_stale_temps, 0, 'a young temporary is kept by default');
	is($store->clean_stale_temps(max_age => 0), 1, '... but not with max_age 0');
	covered('Store::clean_stale_temps/count');

	remove_tree_quietly($master);
	is($store->clean_stale_temps, 0, 'no master: 0');
	covered('Store::clean_stale_temps/no_master');
	is(error_of(sub { $store->walk_master }), "Master directory is missing: $master", 'store.no_master');
	covered('Store::walk_master/store.no_master');
};

# remove_tree_quietly($path): delete a tree a test made.
sub remove_tree_quietly {
	my ($path) = @_;

	require File::Path;
	File::Path::remove_tree($path, { error => \my $ignored });
	return 1;
}

subtest 'Store::journal and language' => sub {
	my $store = new_store();

	my $before = time;
	my ($done) = keeps_globals('journal', sub { $store->journal({ op => 'sync', client => 'pc' }) });
	is($done, 1, 'returns 1');
	$store->journal({ op => 'second', ts => 1 });
	my @lines = split /\n/, read_text($store->journal_path);
	is(scalar @lines, 2, 'one JSON line per event');
	my $event = json_decode($lines[0]);
	is_deeply([ @{$event}{qw(op client)} ], [ 'sync', 'pc' ], 'the event');
	ok($event->{ts} >= $before && $event->{ts} <= time, 'with ts added');
	is(json_decode($lines[1])->{ts}, 1, "an event's own ts wins");
	covered('Store::journal/1');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Store::journal/io.append') unless $CAN_DENY;
		my $journal = File::Basename::dirname($store->journal_path);
		unlink $store->journal_path;
		chmod $CONFIG{read_only}, $journal;
		my $path = $store->journal_path;
		like(error_of(sub { $store->journal({}) }), qr/\ACannot append to \Q$path\E: \S/, 'io.append');
		covered('Store::journal/io.append');
		chmod $CONFIG{writable}, $journal;
	}

	App::FileSync::I18N::register($CONFIG{test_language} => { 'store.bad_client' => 'kaputt: %{reason}s' });
	my $local = App::FileSync::Store->new(root => $store->root, repo => 'docs', language => $CONFIG{test_language});
	is(error_of(sub { $local->base_path('../x') }), "kaputt: bad client id '../x'", "the store's own errors are in its language");
	covered('Store::language');
	App::FileSync::I18N::unregister($CONFIG{test_language});
};

# ============================================================================
# App::FileSync::Admin
# ============================================================================

# A logger that records what it is told, so a side effect the POD documents
# ("logs a debug summary") can be observed.
{
	package Test::Unit::Logger;

	sub new { return bless { lines => [] }, shift }
	for my $level (qw(trace debug info notice warn warning error)) {
		no strict 'refs';
		*{$level} = sub { my $self = shift; push @{ $self->{lines} }, [ $level, @_ ]; return 1 };
	}
}

# new_admin(): an administrator for a fresh root, with a recording logger.
sub new_admin {
	my $root = File::Spec->catdir(tempdir(DIR => $SCRATCH), 'root');
	return App::FileSync::Admin->new(root => $root, logger => Test::Unit::Logger->new);
}

subtest 'Admin::new and root' => sub {
	my $logger = Test::Unit::Logger->new;
	my ($admin) = keeps_globals('Admin->new', sub { App::FileSync::Admin->new(root => '/given', logger => $logger) });
	isa_ok($admin, 'App::FileSync::Admin');
	is((keeps_globals('root', sub { $admin->root }))[0], '/given', 'root: the one given');
	{
		local $ENV{FILESYNC_ROOT} = '/from/env';
		is(App::FileSync::Admin->new(logger => $logger)->root, '/from/env', 'then FILESYNC_ROOT');
		$ENV{FILESYNC_ROOT} = '';
		is(App::FileSync::Admin->new(logger => $logger)->root, '/srv/filesync', 'then /srv/filesync');
	}
	settings_env(sub {
		isa_ok(App::FileSync::Admin->new(root => '/r')->{logger}, 'Log::Abstraction', 'without a logger, one from the settings');
	});
	covered('Admin::new/object', 'Admin::root/path');

	like(error_of(sub { App::FileSync::Admin->new(logger => 'not an object') }), qr/\AAdmin->new: .*\blogger\b/, 'args.invalid');
	covered('Admin::new/args.invalid');
};

subtest 'Admin::repo_create, repo_list and repo_show' => sub {
	my $admin = new_admin();
	my $root = $admin->root;
	is_deeply($admin->repo_list, [], 'a root with no repos: an empty list');
	covered('Admin::repo_list/empty');

	my ($made) = keeps_globals('repo_create', sub { $admin->repo_create(name => 'docs') });
	is_deeply($made, {
		name   => 'docs',
		master => File::Spec->catdir($root, 'master', 'docs'),
		config => App::FileSync::Config::repo_config_path($root, 'docs'),
	}, 'name, master and config paths');
	ok(-d $made->{master}, 'the master directory exists');
	ok(-f App::FileSync::Store->new(root => $root, repo => 'docs')->index_path, 'with an empty index');
	is_deeply(App::FileSync::Config::load_repo($root, 'docs')->{ignore}, [ @App::FileSync::Config::DEFAULT_IGNORE ], 'and the default ignore list');
	covered('Admin::repo_create/created');

	$admin->repo_create(name => 'tuned', trash_days => 0, max_deletes => 0, max_delete_percent => 100, ignore => [ '*.bak' ]);
	my $tuned = App::FileSync::Config::load_repo($root, 'tuned');
	is_deeply([ @{$tuned}{qw(trash_days max_deletes max_delete_percent)} ], [ 0, 0, 100 ], 'the limits given are stored, 0 included');
	is_deeply($tuned->{ignore}, [ '*.bak' ], 'and the ignore list');
	$admin->repo_create(name => 'empty-ignore', ignore => []);
	is_deeply(App::FileSync::Config::load_repo($root, 'empty-ignore')->{ignore}, [ @App::FileSync::Config::DEFAULT_IGNORE ],
		'an empty ignore list means the default');
	is(error_of(sub { $admin->repo_create(name => 'x', max_delete_percent => 101) }),
		"Admin::repo_create: 'max_delete_percent' must be no more than 100, not 101", 'a percentage above 100 is refused');
	covered('Admin::repo_create/limits');

	is(error_of(sub { $admin->repo_create(name => '../etc') }), "Invalid repo name: bad repo name '../etc'", 'admin.bad_repo');
	is(error_of(sub { $admin->repo_create() }), 'Invalid repo name: missing repo name', 'no name at all');
	is(error_of(sub { $admin->repo_create(name => 'a' x 65) }), 'Invalid repo name: repo name is too long', 'more than 64 characters');
	covered('Admin::repo_create/admin.bad_repo');

	is(error_of(sub { $admin->repo_create(name => 'docs') }), "Repo 'docs' already exists at $made->{config}", 'admin.repo_exists');
	covered('Admin::repo_create/admin.repo_exists');

	my ($list) = keeps_globals('repo_list', sub { $admin->repo_list });
	is_deeply($list, [ 'docs', 'empty-ignore', 'tuned' ], 'repo_list: the names, sorted');
	covered('Admin::repo_list/names');

	$admin->client_allow(repo => 'docs', client => 'zed');
	$admin->client_allow(repo => 'docs', client => 'amy');
	my ($show) = keeps_globals('repo_show', sub { $admin->repo_show('docs') });
	is($show->{config}{name}, 'docs', 'repo_show: the config');
	is($show->{master}, $made->{master}, '... the master');
	is($show->{meta}, App::FileSync::Config::repo_meta_dir($root, 'docs'), '... the metadata directory');
	is_deeply($show->{clients}, [ 'amy', 'zed' ], '... and the clients, sorted');
	covered('Admin::repo_show/details');
	is(error_of(sub { $admin->repo_show('a/b') }), "Invalid repo name: bad repo name 'a/b'", 'repo_show: admin.bad_repo');
	covered('Admin::repo_show/admin.bad_repo');
	is(error_of(sub { $admin->repo_show('nope') }), "No such repo 'nope' under $root (run filesync-admin repo create)", 'config.no_repo');
	covered('Admin::repo_show/config.no_repo');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Admin::repo_create/admin.root_unwritable') unless $CAN_DENY;
		my $locked = read_only_dir('admin-root-locked');
		my $blocked = App::FileSync::Admin->new(root => $locked, logger => Test::Unit::Logger->new);
		is(error_of(sub { $blocked->repo_create(name => 'docs') }),
			"Server root '$locked' is not writable by this account ($locked); chown it to the account that runs filesync-admin and filesync-server, or use --root elsewhere",
			'admin.root_unwritable');
		covered('Admin::repo_create/admin.root_unwritable');
		chmod $CONFIG{writable}, $locked;
	}
};

subtest 'Admin::client_allow, client_list and client_forget' => sub {
	my $admin = new_admin();
	my $root = $admin->root;
	$admin->repo_create(name => 'docs');

	my ($allowed) = keeps_globals('client_allow', sub { $admin->client_allow(repo => 'docs', client => 'laptop') });
	is_deeply($allowed, { client => 'laptop', role => 'client' }, 'client is the default role');
	is_deeply($admin->client_allow(repo => 'docs', client => 'mirror', role => 'replica'), { client => 'mirror', role => 'replica' }, 'a replica');
	is_deeply($admin->client_allow(repo => 'docs', client => 'laptop', role => 'replica')->{role}, 'replica', 'allowing again changes the role');
	$admin->client_allow(repo => 'docs', client => 'laptop');
	covered('Admin::client_allow/allowed');

	is(error_of(sub { $admin->client_allow(repo => 'docs', client => '-x') }), "Invalid client id: bad client id '-x'", 'admin.bad_client');
	is(error_of(sub { $admin->client_allow(repo => 'docs') }), 'Invalid client id: missing client id', 'no client');
	covered('Admin::client_allow/admin.bad_client');
	is(error_of(sub { $admin->client_allow(repo => 'docs', client => 'x', role => 'admin') }), "Invalid role 'admin' (want client, replica)", 'admin.bad_role');
	covered('Admin::client_allow/admin.bad_role');
	is(error_of(sub { $admin->client_allow(repo => '..', client => 'x') }), "Invalid repo name: bad repo name '..'", 'admin.bad_repo');
	covered('Admin::client_allow/admin.bad_repo');
	is(error_of(sub { $admin->client_allow(repo => 'nope', client => 'x') }), "No such repo 'nope' under $root (run filesync-admin repo create)",
		'config.no_repo');
	covered('Admin::client_allow/config.no_repo');

	my $store = App::FileSync::Store->new(root => $root, repo => 'docs');
	$store->save_base('laptop', { a => { t => 'f' } });
	my ($list) = keeps_globals('client_list', sub { $admin->client_list('docs') });
	is_deeply($list, [ { client => 'laptop', role => 'client', base => 1 }, { client => 'mirror', role => 'replica', base => 0 } ],
		'sorted by id, with role and whether a base is held');
	covered('Admin::client_list/clients');
	is(error_of(sub { $admin->client_list('nope') }), "No such repo 'nope' under $root (run filesync-admin repo create)", 'client_list: config.no_repo');
	covered('Admin::client_list/config.no_repo');

	my ($forgot) = keeps_globals('client_forget', sub { $admin->client_forget(repo => 'docs', client => 'laptop') });
	is_deeply($forgot, { removed => 1, path => $store->base_path('laptop') }, 'the base is removed');
	ok(!-e $store->base_path('laptop'), '... from disk');
	is_deeply([ map { $_->{client} } @{ $admin->client_list('docs') } ], [ 'laptop', 'mirror' ], '... and the client stays allowed');
	covered('Admin::client_forget/removed');
	is_deeply($admin->client_forget(repo => 'docs', client => 'laptop'), { removed => 0, path => $store->base_path('laptop') }, 'no base: removed 0');
	covered('Admin::client_forget/absent');
	is(error_of(sub { $admin->client_forget(repo => 'docs', client => 'a b') }), "Store: bad client id 'a b'", 'store.bad_client');
	covered('Admin::client_forget/store.bad_client');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Admin::client_forget/io.remove') unless $CAN_DENY;
		$store->save_base('mirror', {});
		my $clients = File::Basename::dirname($store->base_path('mirror'));
		chmod $CONFIG{read_only}, $clients;
		my $base = $store->base_path('mirror');
		like(error_of(sub { $admin->client_forget(repo => 'docs', client => 'mirror') }), qr/\ACannot remove \Q$base\E: \S/, 'io.remove');
		covered('Admin::client_forget/io.remove');
		chmod $CONFIG{writable}, $clients;
	}
};

subtest 'Admin::journal_dir and journal_read' => sub {
	my $admin = new_admin();
	my $root = $admin->root;
	$admin->repo_create(name => 'docs');

	my ($dir) = keeps_globals('journal_dir', sub { $admin->journal_dir('docs') });
	is($dir, File::Spec->catdir(App::FileSync::Config::repo_meta_dir($root, 'docs'), 'journal'), 'ROOT/.filesync/repos/REPO/journal');
	covered('Admin::journal_dir/path');
	is(error_of(sub { $admin->journal_dir('nope') }), "No such repo 'nope' under $root (run filesync-admin repo create)", 'config.no_repo');
	covered('Admin::journal_dir/config.no_repo');

	my @events = (
		{ ts => $CONFIG{day_epoch} - 10, action => 'session', client => 'a', exit => 0, conflicts => 0 },
		{ ts => $CONFIG{day_epoch} + 10, action => 'session', client => 'b', exit => 3, conflicts => 2 },
		{ ts => $CONFIG{day_epoch} + 86_400 + 5, action => 'session', client => 'a', exit => 1 },
		{ ts => $CONFIG{day_epoch} + 20, action => 'reindex' },
	);
	write_atomic(File::Spec->catfile($dir, '2026-10.jsonl'), join('', map { json_encode($_) . "\n" } @events[0, 1, 3]) . '{"ts":9,"torn');
	write_atomic(File::Spec->catfile($dir, '2026-11.jsonl'), json_encode($events[2]) . "\n");
	write_atomic(File::Spec->catfile($dir, 'notes.txt'), "ignored\n");

	my ($all) = keeps_globals('journal_read', sub { $admin->journal_read(repo => 'docs') });
	is_deeply($all, [ @events[0, 1, 3, 2] ], 'every event, oldest first, from every month');
	covered('Admin::journal_read/events');
	is(scalar(grep { ($_->{ts} || 0) == 9 } @{$all}), 0, 'a torn final line is skipped');
	covered('Admin::journal_read/torn_line');

	is_deeply($admin->journal_read(repo => 'docs', client => 'a'), [ @events[0, 2] ], 'client');
	is_deeply($admin->journal_read(repo => 'docs', since => '2026-10-22'), [ @events[1, 3, 2] ], 'since a date: from midnight');
	is_deeply($admin->journal_read(repo => 'docs', until => '2026-10-22'), [ @events[0, 1, 3] ], 'until a date: to its last second');
	is_deeply($admin->journal_read(repo => 'docs', since => $CONFIG{day_epoch} + 10, until => $CONFIG{day_epoch} + 10), [ $events[1] ],
		'epochs, inclusive');
	is_deeply($admin->journal_read(repo => 'docs', exits => [ 1, 3 ]), [ @events[1, 2] ], 'exits');
	is_deeply($admin->journal_read(repo => 'docs', warnings => 1), [ $events[1] ], 'warnings: sessions with conflict copies');
	is_deeply($admin->journal_read(repo => 'docs', limit => 2), [ @events[3, 2] ], 'limit: the newest N');
	covered('Admin::journal_read/filters');

	is(error_of(sub { $admin->journal_read(repo => 'docs', since => 'soon') }), "Bad --since 'soon' (use YYYY-MM-DD or an epoch)", 'when.bad');
	is(error_of(sub { $admin->journal_read(repo => 'docs', until => 'later') }), "Bad --until 'later' (use YYYY-MM-DD or an epoch)", '... for until');
	covered('Admin::journal_read/when.bad');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Admin::journal_read/io.read') unless $CAN_DENY;
		my $file = File::Spec->catfile($dir, '2026-11.jsonl');
		chmod 0, $file;
		like(error_of(sub { $admin->journal_read(repo => 'docs') }), qr/\ACannot read \Q$file\E: \S/, 'io.read');
		covered('Admin::journal_read/io.read');
		chmod $CONFIG{file_mode}, $file;
	}
};

subtest 'Admin::verify and reindex' => sub {
	my $admin = new_admin();
	my $root = $admin->root;
	my $master = $admin->repo_create(name => 'docs')->{master};
	write_atomic(File::Spec->catfile($master, $_), $_) for 'a.txt', 'b.txt';

	my ($dry) = keeps_globals('reindex', sub { $admin->reindex(repo => 'docs', dry_run => 1) });
	my $store = App::FileSync::Store->new(root => $root, repo => 'docs');
	is_deeply([ @{$dry}{qw(repo master index files dirs bytes dry_run written)} ], [ 'docs', $master, $store->index_path, 2, 0, 10, 1, 0 ],
		'dry run: repo, master, index, counts, nothing written');
	is_deeply($store->load_index, {}, '... the index is untouched');
	covered('Admin::reindex/dry_run');

	my $before = $admin->verify(repo => 'docs');
	is_deeply([ map { $_->{p} } @{ $before->{extra} } ], [ 'a.txt', 'b.txt' ], 'verify: files the index lacks are extra');
	is($before->{ok}, 0, '... so not ok');

	my $done = $admin->reindex(repo => 'docs');
	is_deeply([ @{$done}{qw(files dry_run written)} ], [ 2, 0, 1 ], 'reindex writes the index');
	is_deeply($done->{skipped}, {}, '... with nothing skipped');
	is_deeply([ sort keys %{ $store->load_index } ], [ 'a.txt', 'b.txt' ], '... describing the tree');
	my ($event) = grep { ($_->{action} || '') eq 'reindex' } @{ $admin->journal_read(repo => 'docs') };
	is_deeply([ @{$event}{qw(files result)} ], [ 2, 'ok' ], '... and journals it');
	covered('Admin::reindex/written');

	my ($report) = keeps_globals('verify', sub { $admin->verify(repo => 'docs') });
	is($report->{ok}, 1, 'verify: the master now agrees with its index');
	is_deeply([ @{$report}{qw(repo master)} ], [ 'docs', $master ], '... with repo and master added');
	my $logged = (grep { $_->[0] eq 'debug' && $_->[1] eq 'verify finished' } @{ $admin->{logger}{lines} })[-1];
	is_deeply($logged->[2], { repo => 'docs', files => 2, modified => 0, missing => 0, extra => 0, ok => 1 }, '... and logs a debug summary');
	my $path = File::Spec->catfile($master, 'a.txt');
	my $mtime = (Time::HiRes::stat($path))[9];
	write_atomic($path, 'A.TXT');
	set_mtime($path, $mtime);
	is($admin->verify(repo => 'docs')->{ok}, 1, 'a shallow verify trusts size and mtime');
	is($admin->verify(repo => 'docs', deep => 1)->{modified}[0]{p}, 'a.txt', 'deep rehashes');
	is($admin->verify(repo => 'docs', sample => 5)->{sampled}, 2, 'sample');
	covered('Admin::verify/report');

	is(error_of(sub { $admin->verify(repo => 'nope') }), "No such repo 'nope' under $root (run filesync-admin repo create)", 'verify: config.no_repo');
	covered('Admin::verify/config.no_repo');
	is(error_of(sub { $admin->reindex(repo => 'nope') }), "No such repo 'nope' under $root (run filesync-admin repo create)", 'reindex: config.no_repo');
	covered('Admin::reindex/config.no_repo');

	my $lock = $store->acquire_lock;
	is(error_of(sub { $admin->reindex(repo => 'docs') }), "Another sync session holds the lock for repo 'docs'", 'admin.locked');
	covered('Admin::reindex/admin.locked');
	close $lock;
};

subtest 'Admin::restore' => sub {
	my $admin = new_admin();
	my $root = $admin->root;
	my $master = $admin->repo_create(name => 'docs')->{master};
	my $store = App::FileSync::Store->new(root => $root, repo => 'docs');
	for my $day (0, 1) {
		write_atomic(File::Spec->catfile($master, 'notes', 'n.txt'), "day $day");
		$store->move_to_trash('notes/n.txt', $CONFIG{day_epoch} + $day * 86_400);
	}

	my ($listed) = keeps_globals('restore list', sub { $admin->restore(repo => 'docs', path => 'notes/n.txt', list => 1) });
	is_deeply([ map { $_->{date} } @{ $listed->{versions} } ], [ '2026-10-23', '2026-10-22' ], 'list: the versions, newest first');
	is_deeply([ @{$listed}{qw(repo path)} ], [ 'docs', 'notes/n.txt' ], '... with repo and path');
	ok(defined $listed->{versions}[0]{size}, '... as version_info rows');
	covered('Admin::restore/list');

	my $out = tempdir(DIR => $SCRATCH);
	my $export = $admin->restore(repo => 'docs', path => 'notes/n.txt', to => $out, date => '2026-10-22');
	my $exported = File::Spec->catfile($out, 'notes', 'n.txt');
	is_deeply($export, { repo => 'docs', path => 'notes/n.txt', to => $exported, from => $listed->{versions}[1]{path}, date => '2026-10-22',
		sha256 => Digest::SHA::sha256_hex('day 0'), into_master => 0 }, 'an export: the chosen day, copied under to');
	is(read_text($exported), 'day 0', '... with that day\'s contents');
	covered('Admin::restore/export');

	my ($back) = keeps_globals('restore', sub { $admin->restore(repo => 'docs', path => 'notes/n.txt') });
	is($back->{into_master}, 1, 'by default, into the master');
	is($back->{date}, '2026-10-23', '... the newest version');
	is(read_text(File::Spec->catfile($master, 'notes', 'n.txt')), 'day 1', '... in place');
	ok($store->load_index->{'notes/n.txt'}, '... and the index is rebuilt');
	ok(-e $listed->{versions}[0]{path}, 'the trash entry is kept');
	my @restores = grep { ($_->{action} || '') eq 'restore' } @{ $admin->journal_read(repo => 'docs') };
	is(scalar @restores, 2, 'each restore is journalled');
	covered('Admin::restore/into_master');

	is(error_of(sub { $admin->restore(repo => 'docs', path => '../x') }), "Unsafe path '../x': parent path component", 'admin.unsafe_path');
	is(error_of(sub { $admin->restore(repo => 'docs') }), "Unsafe path '': missing path", 'no path');
	covered('Admin::restore/admin.unsafe_path');
	is(error_of(sub { $admin->restore(repo => 'docs', path => 'never.txt') }), "No trashed version of 'never.txt' in repo 'docs'", 'admin.no_versions');
	covered('Admin::restore/admin.no_versions');
	is(error_of(sub { $admin->restore(repo => 'docs', path => 'notes/n.txt', date => '22/10/2026') }),
		"Bad --date '22/10/2026' (want YYYY-MM-DD)", 'admin.bad_date');
	covered('Admin::restore/admin.bad_date');
	is(error_of(sub { $admin->restore(repo => 'docs', path => 'notes/n.txt', date => '2026-01-01') }),
		"No version of 'notes/n.txt' in the trash for 2026-01-01", 'admin.no_version_on');
	covered('Admin::restore/admin.no_version_on');
	my $master_copy = File::Spec->catfile($master, 'notes', 'n.txt');
	is(error_of(sub { $admin->restore(repo => 'docs', path => 'notes/n.txt') }), "Refusing to overwrite $master_copy; move it aside first",
		'admin.exists');
	covered('Admin::restore/admin.exists');
	{
		my $plain = File::Spec->catfile($out, 'plain');
		write_atomic($plain, '');
		my $guard = mock_scoped 'App::FileSync::Admin::ensure_dir' => sub { $_[0] };
		is(error_of(sub { $admin->restore(repo => 'docs', path => 'notes/n.txt', to => $plain) }), "Restore target $plain is not a directory",
			'admin.not_dir');
		covered('Admin::restore/admin.not_dir');
	}

	SKIP: {
		skip_states('no symlinks on Windows', 1, 'Admin::restore/store.symlink') if $^O eq $CONFIG{win32};
		require File::Path;
		File::Path::remove_tree(File::Spec->catdir($master, 'notes'));
		symlink tempdir(DIR => $SCRATCH), File::Spec->catdir($master, 'notes');
		my $link = File::Spec->catdir($master, 'notes');
		is(error_of(sub { $admin->restore(repo => 'docs', path => 'notes/n.txt') }), "Refusing to write through symlinked directory $link",
			'store.symlink');
		covered('Admin::restore/store.symlink');
	}
};

# ============================================================================
# App::FileSync::Server
# ============================================================================

# A session is served by a forked child that talks to the test over two
# pipes, so the test plays the client and can send anything at all - which is
# the only way to reach the messages a well-behaved client never provokes.
# The child exits with what run() returned (or $SERVE{died} if it died), and
# mocks set up before the fork apply inside it.
Readonly my %SERVE => (
	client      => 'pc-1',
	repo        => 'docs',
	role        => 'client',
	old         => 1_700_000_000,
	new         => 1_700_000_100,
	died        => 2,
	past_end    => 999,
	bad_block   => 1,
	locked_code => 'locked',
	bad_proto   => 99,
);

# server_repo(%create): a root with one repo and no deletion limits.
# Returns ($root, $store, $master).
sub server_repo {
	my (%create) = @_;

	my $admin = new_admin();
	$admin->repo_create(name => $SERVE{repo}, max_deletes => 0, max_delete_percent => 0, %create);
	my $store = App::FileSync::Store->new(root => $admin->root, repo => $SERVE{repo});
	return ($admin->root, $store, $store->master_dir);
}

# serve($root): fork a server for the pinned client; returns the session.
sub serve {
	my ($root) = @_;

	pipe(my $server_in, my $test_out) or die "pipe: $!";
	pipe(my $test_in, my $server_out) or die "pipe: $!";
	my $pid = fork() // die "fork: $!";
	unless ($pid) {
		close $test_out;
		close $test_in;
		my $ran = eval {
			App::FileSync::Server->new(
				root       => $root,
				repo       => $SERVE{repo},
				client     => $SERVE{client},
				role       => $SERVE{role},
				connection => App::FileSync::Protocol->new(in => $server_in, out => $server_out),
				logger     => Test::Unit::Logger->new,
			)->run;
		};
		POSIX::_exit(defined $ran ? $ran : $SERVE{died});
	}
	close $server_in;
	close $server_out;
	return { pid => $pid, conn => App::FileSync::Protocol->new(in => $test_in, out => $test_out) };
}

# exchange($session, \%message, $bytes): send one request, return the reply,
# with any data it carries in {data}.
sub exchange {
	my ($session, $message, $bytes) = @_;

	my $conn = $session->{conn};
	defined $bytes ? $conn->send_data($message, $bytes) : $conn->send($message);
	my $reply = $conn->recv;
	$reply->{data} = $conn->read_data($reply) if $reply && $reply->{len};
	return $reply;
}

# ended($session): hang up and return the child's exit (what run returned).
sub ended {
	my ($session) = @_;

	close $session->{conn}{out};
	close $session->{conn}{in};
	waitpid($session->{pid}, 0);
	return $? >> 8;
}

# hello($session, %override): the opening exchange.
sub hello {
	my ($session, %override) = @_;

	return exchange($session, {
		cmd   => 'hello',
		proto => $App::FileSync::Constants::PROTOCOL_VERSION,
		(map { $_ => $SERVE{$_} } qw(client repo role)),
		%override,
	});
}

# entry($bytes, $mtime): a client manifest entry for that content.
sub entry {
	my ($bytes, $mtime) = @_;

	return { t => 'f', h => Digest::SHA::sha256_hex($bytes), s => length $bytes, m => $mtime // $SERVE{old},
		mode => $App::FileSync::Constants::DEFAULT_FILE_MODE };
}

# planned($root, \%manifest, %hello): a session that has sent its manifest
# and asked for the plan.  {actions} maps each path to its planned action.
sub planned {
	my ($root, $manifest, %hello) = @_;

	my $session = serve($root);
	$session->{hello} = hello($session, %hello);
	die "hello refused: $session->{hello}{error}" unless $session->{hello}{ok};
	my $entries = [ map { { p => $_, %{ $manifest->{$_} } } } sort keys %{$manifest} ];
	die 'manifest refused' unless exchange($session, { cmd => 'manifest', part => 0, of => 1, entries => $entries })->{ok};
	$session->{plan} = exchange($session, { cmd => 'plan' });
	$session->{actions} = { map { $_->{p} => $_ } @{ $session->{plan}{actions} || [] } };
	return $session;
}

# refused($session, @steps): run [message, bytes] steps until one fails, and
# return its error - provided it was fatal and run() returned 0.  Anything
# else comes back as a description, so the caller's "is" shows what happened.
sub refused {
	my ($session, @steps) = @_;

	my $reply;
	for my $step (@steps) {
		$reply = exchange($session, @{$step});
		last unless $reply && $reply->{ok};
	}
	my $exit = ended($session);
	return $reply->{error} if $reply && !$reply->{ok} && $reply->{fatal} && $exit == 0;
	return "not refused (run gave $exit): " . json_encode($reply);
}

# put_steps($path, $bytes, %override): put, one chunk and chunk_end.
sub put_steps {
	my ($path, $bytes, %override) = @_;

	return (
		[ { cmd => 'put', p => $path, %{ entry($bytes) }, %override } ],
		[ { cmd => 'chunk', p => $path }, $bytes ],
		[ { cmd => 'chunk_end', p => $path } ],
	);
}

# journal_events($store): the events journalled this month.
sub journal_events {
	my ($store) = @_;

	return [] unless -e $store->journal_path;
	return [ map { json_decode($_) } split /\n/, read_text($store->journal_path) ];
}

subtest 'Server::new' => sub {
	my ($conn) = loopback();
	my %pinned = (root => '/srv', repo => 'docs', client => 'pc-1', role => 'client', connection => $conn);

	my ($server) = keeps_globals('Server->new', sub { App::FileSync::Server->new(%pinned, logger => Test::Unit::Logger->new) });
	isa_ok($server, 'App::FileSync::Server');
	settings_env(sub {
		isa_ok(App::FileSync::Server->new(%pinned)->{logger}, 'Log::Abstraction', 'without a logger, one from the settings');
	});
	isa_ok(App::FileSync::Server->new(%pinned, role => 'replica'), 'App::FileSync::Server', 'a replica');
	covered('Server::new/object');

	for my $required (qw(root repo client role)) {
		my %args = %pinned;
		delete $args{$required};
		is(error_of(sub { App::FileSync::Server->new(%args) }), "Server: no $required given", "server.missing: $required");
	}
	is(error_of(sub { App::FileSync::Server->new(%pinned, root => '') }), 'Server: no root given', '... or empty');
	covered('Server::new/server.missing');
	is(error_of(sub { App::FileSync::Server->new(%pinned, role => 'admin') }), "Server: bad role 'admin'", 'server.bad_role');
	covered('Server::new/server.bad_role');
	is(error_of(sub { App::FileSync::Server->new(%pinned, repo => '../x') }), "Server: bad repo name '../x'", 'server.bad_id: repo');
	is(error_of(sub { App::FileSync::Server->new(%pinned, client => '-x') }), "Server: bad client id '-x'", 'server.bad_id: client');
	covered('Server::new/server.bad_id');
	delete $pinned{connection};
	is(error_of(sub { App::FileSync::Server->new(%pinned) }), 'Server: no connection', 'server.no_connection');
	covered('Server::new/server.no_connection');
};

subtest 'Server::validate_forced_command' => sub {
	my %pinned = (repo => 'docs', client => 'pc-1', role => 'client');
	my $proto = $App::FileSync::Constants::PROTOCOL_VERSION;

	# Agreement: no command at all, or one that names only the pinned values.
	for my $original (undef, '', '   ', "filesync-server --repo docs --client pc-1 --role client --proto $proto",
		'/usr/local/bin/filesync-server --repo=docs', '--client pc-1') {
		my @got = keeps_globals('validate_forced_command', sub { App::FileSync::Server::validate_forced_command($original, \%pinned) });
		returns_ok(\@got, { type => 'arrayref', min => 2, max => 2 }, 'a two-element list');
		is_deeply(\@got, [ 1, undef ], 'accepted: ' . ($original // 'undef'));
	}
	covered('Server::validate_forced_command/1');

	my @refusals = (
		[ program  => 'rm -rf /',                   "unexpected program 'rm' in the remote command" ],
		[ program  => '/tmp/filesync-server-evil',  "unexpected program '/tmp/filesync-server-evil' in the remote command" ],
		[ argument => 'filesync-server docs',       "unexpected argument 'docs' in the remote command" ],
		[ no_value => 'filesync-server --repo',     'the remote command gives --repo without a value' ],
		[ flag     => '--root /tmp',                'the remote command may not set --root' ],
		[ proto    => '--proto 1',                  "the remote command asks for protocol '1'" ],
		[ pinned   => '--repo other',               "the remote command asks for repo 'other' but this key is pinned to 'docs'" ],
		[ pinned   => '--role=replica',             "the remote command asks for role 'replica' but this key is pinned to 'client'" ],
	);
	for my $case (@refusals) {
		my ($state, $original, $reason) = @{$case};
		is_deeply([ App::FileSync::Server::validate_forced_command($original, \%pinned) ], [ 0, $reason ], "forced.$state: $original");
	}
	covered(map { "Server::validate_forced_command/forced.$_" } qw(program argument no_value flag proto pinned));
};

subtest 'Server::run sessions' => sub {
	if ($^O eq $CONFIG{win32}) {
		delete @LEDGER{ grep { m{\AServer::(?:run|session)/} } keys %LEDGER };
		plan skip_all => 'the session tests fork a server';
	}

	# One session that does everything a client may: push (whole and by
	# delta), mkdir, pull, delete either side, then done.
	subtest 'a whole session' => sub {
		my ($root, $store, $master) = server_repo();
		write_atomic(File::Spec->catfile($master, 'down.txt'), 'from master');
		write_atomic(File::Spec->catfile($master, 'gone.txt'), 'doomed');
		my $walked = $store->walk_master->{manifest};
		$store->save_base($SERVE{client}, { 'gone.txt' => $walked->{'gone.txt'}, 'old.txt' => entry('stale') });

		my $session = planned($root, {
			'up.txt'    => entry('pushed'),
			'delta.txt' => entry('by delta'),
			'newdir'    => { t => 'd' },
			'old.txt'   => entry('stale'),
		});
		my $hello = $session->{hello};
		is_deeply([ @{$hello}{qw(ok proto)} ], [ 1, $App::FileSync::Constants::PROTOCOL_VERSION ], 'hello: ok, with the protocol');
		is($hello->{repo}{name}, 'docs', '... the repo');
		is_deeply([ sort keys %{ $hello->{policy} } ], [ qw(ignore max_delete_percent max_deletes trash_days) ], '... and its policy');
		is_deeply({ map { $_ => $session->{actions}{$_}{a} } keys %{ $session->{actions} } }, {
			'up.txt' => 'push', 'delta.txt' => 'push', 'newdir' => 'push',
			'down.txt' => 'pull', 'gone.txt' => 'delete_remote', 'old.txt' => 'delete_local',
		}, 'the plan');

		my @replies = map { exchange($session, @{$_}) } put_steps('up.txt', 'pushed');
		is_deeply([ map { $_->{ok} } @replies ], [ 1, 1, 1 ], 'put, chunk and chunk_end');
		is($replies[1]{off}, length 'pushed', '... the chunk reports the offset reached');
		is_deeply(exchange($session, { cmd => 'sig', p => 'delta.txt' }), { ok => 1, delta => 0 }, 'sig: no old file, so no signature');
		ok(exchange($session, { cmd => 'delta', p => 'delta.txt', %{ entry('by delta') } })->{ok}, 'delta');
		ok(exchange($session, { cmd => 'dlit', p => 'delta.txt' }, 'by delta')->{ok}, 'dlit');
		is_deeply(exchange($session, { cmd => 'delta_end', p => 'delta.txt' }), { ok => 1, delta => 1 }, 'delta_end');
		ok(exchange($session, { cmd => 'mkdir', p => 'newdir' })->{ok}, 'mkdir');
		my $got = exchange($session, { cmd => 'get', p => 'down.txt' });
		is_deeply([ @{$got}{qw(ok eof s data)} ], [ 1, 1, length('from master'), 'from master' ], 'get: the whole file');
		ok(exchange($session, { cmd => 'ack', p => 'down.txt', %{ entry('from master', $got->{m}) } })->{ok}, 'ack the pull');
		ok(defined exchange($session, { cmd => 'del', p => 'gone.txt' })->{trash}, 'del: says where the file went');
		ok(exchange($session, { cmd => 'ack', p => 'old.txt', deleted => 1 })->{ok}, 'ack the local deletion');
		my $done = exchange($session, { cmd => 'done' });
		is_deeply($done, { ok => 1, summary => { pulled => 1, pushed => 3, deleted => 2, conflicts => 0 } }, 'done: the summary');
		is(ended($session), 1, 'run returned 1');
		covered('Server::run/1');

		is(read_text(File::Spec->catfile($master, 'up.txt')), 'pushed', 'the push is in the master');
		is(read_text(File::Spec->catfile($master, 'delta.txt')), 'by delta', '... and the delta push');
		ok(-d File::Spec->catdir($master, 'newdir'), '... and the directory');
		ok(!-e File::Spec->catfile($master, 'gone.txt'), 'the deletion was carried out');
		is_deeply([ sort keys %{ $store->load_index } ], [ qw(delta.txt down.txt newdir up.txt) ], 'the index is saved');
		is_deeply([ sort keys %{ $store->load_base($SERVE{client}) } ], [ qw(delta.txt down.txt newdir up.txt) ], '... and the base');
		my $last = journal_events($store)->[-1];
		is_deeply([ @{$last}{qw(action result exit client)} ], [ 'session', 'ok', 0, $SERVE{client} ], 'the session is journalled');
	};

	subtest 'a dry run changes nothing' => sub {
		my ($root, $store, $master) = server_repo();
		my $session = planned($root, { 'up.txt' => entry('pushed') }, dry_run => 1);
		is($session->{actions}{'up.txt'}{a}, 'push', 'the plan is made');
		is_deeply(exchange($session, { cmd => 'done' })->{summary}{pushed}, 1, 'done without doing it');
		is(ended($session), 1, 'run returned 1');
		ok(!-e File::Spec->catfile($master, 'up.txt'), 'nothing was written');
		is_deeply(journal_events($store), [], '... or journalled');
		covered('Server::run/dry_run');
	};

	# The refusals a session can open with.
	subtest 'refused sessions' => sub {
		my ($root, $store) = server_repo();

		my $session = serve($root);
		is(hello($session, proto => $SERVE{bad_proto})->{error}, 'Unsupported protocol version', 'server.proto');
		is(ended($session), 0, 'run returned 0');
		covered('Server::run/0', 'Server::run/server.proto');
		is_deeply(journal_events($store), [], 'a session refused before the repo opened is not journalled');
		covered('Server::run/no_journal_before_repo');

		$session = serve($root);
		is(refused($session, [ { cmd => 'hello', proto => $App::FileSync::Constants::PROTOCOL_VERSION, repo => 'docs', role => 'client', client => 'other' } ]),
			"Session is pinned to client 'pc-1' but the client asked for 'other'", 'server.pinned');
		covered('Server::run/server.pinned');

		$session = serve($root);
		hello($session);
		is(refused($session, [ { cmd => 'bogus' } ]), "Unknown command 'bogus'", 'server.unknown');
		covered('Server::run/server.unknown');
		my $failed = journal_events($store)->[-1];
		is_deeply([ @{$failed}{qw(action result exit error)} ], [ 'session', 'error', 1, "Unknown command 'bogus'" ],
			'a failed session is journalled with exit 1');
		covered('Server::run/journal_failure');

		my $lock = $store->acquire_lock;
		$session = serve($root);
		my $reply = hello($session);
		is_deeply([ @{$reply}{qw(ok fatal code error)} ], [ 0, 1, $SERVE{locked_code}, "Another sync session holds the lock for repo 'docs'" ],
			'server.locked, with its code');
		is(ended($session), 0, '... run returned 0');
		close $lock;
		covered('Server::run/server.locked');
		is_deeply([ @{ journal_events($store)->[-1] }{qw(exit locked)} ], [ 2, 1 ], 'a lock refusal is journalled with exit 2');
		covered('Server::run/journal_locked');

		my $admin = App::FileSync::Admin->new(root => $root, logger => Test::Unit::Logger->new);
		$admin->client_allow(repo => 'docs', client => 'someone-else');
		$session = serve($root);
		is(hello($session)->{error}, "Client 'pc-1' is not allowed on repo 'docs'", 'server.not_allowed');
		ended($session);
		covered('Server::run/server.not_allowed');
		$admin->client_allow(repo => 'docs', client => $SERVE{client}, role => 'replica');
		$session = serve($root);
		is(hello($session)->{error}, "Client 'pc-1' is registered as 'replica', not 'client'", 'server.wrong_role');
		ended($session);
		covered('Server::run/server.wrong_role');
	};

	# The client is never told where the server keeps its files.
	subtest 'server paths are hidden from the client' => sub {
		my ($root, $store, $master) = server_repo();
		write_atomic($store->index_path, '{broken');
		my $session = serve($root);
		my $error = hello($session)->{error};
		ended($session);
		like($error, qr{\ACannot parse \[server root\][\\/]\.filesync[\\/]}, 'the server root becomes a placeholder');
		unlike($error, qr/\Q$root\E/, '... and is not shown');
		like(journal_events($store)->[-1]{error}, qr/\Q$root\E/, 'the journal keeps the full path');

		unlink $store->index_path;
		symlink tempdir(DIR => $SCRATCH), File::Spec->catdir($master, 'link');
		$session = planned($root, { 'link/x.txt' => entry('x') });
		is(refused($session, put_steps('link/x.txt', 'x')), 'Refusing to write through symlinked directory link',
			'a path in the master is relative to the repo');
		covered('Server::run/paths_hidden');
	};

	subtest 'manifest errors' => sub {
		my ($root) = server_repo();
		my @cases = (
			[ manifest_list  => 'x',                                    'Manifest is not a list' ],
			[ manifest_entry => [ 'x' ],                                'Manifest entry is not an object' ],
			[ manifest_path  => [ { p => '../x' } ],                    'Manifest path rejected: parent path component' ],
			[ manifest_field => [ { p => 'a', t => 'l' } ],             "Bad manifest field 't' for a" ],
			[ manifest_field => [ { p => 'a', t => 'f', s => 1 } ],     "Bad manifest field 'h' for a" ],
			[ manifest_field => [ { p => 'a', %{ entry('x') }, s => -1 } ], "Bad manifest field 's' for a" ],
			[ manifest_field => [ { p => 'a', %{ entry('x') }, m => 'noon' } ], "Bad manifest field 'm' for a" ],
		);
		for my $case (@cases) {
			my ($state, $entries, $text) = @{$case};
			my $session = serve($root);
			hello($session);
			is(refused($session, [ { cmd => 'manifest', entries => $entries } ]), $text, "server.$state");
		}
		covered(map { "Server::session/server.$_" } qw(manifest_list manifest_entry manifest_path manifest_field));
	};

	subtest 'the deletion guard' => sub {
		my ($root, $store, $master) = server_repo(max_deletes => 1);
		write_atomic(File::Spec->catfile($master, $_), $_) for 'a.txt', 'b.txt';
		$store->save_base($SERVE{client}, $store->walk_master->{manifest});

		my $session = planned($root, {});
		ended($session);
		is($session->{plan}{error}, 'refusing to delete 2 files (limit is 1); rerun with --force if this is intended', 'server.refused');
		covered('Server::session/server.refused');
		$session = planned($root, {}, force => 1);
		ended($session);
		is(scalar keys %{ $session->{actions} }, 2, '--force lets the plan through');
	};

	# Each refusal of a request needs a session of its own: down.txt is
	# planned as a pull and up.txt as a push.
	subtest 'request errors' => sub {
		my ($root, $store, $master) = server_repo();
		my $down = File::Spec->catfile($master, 'down.txt');
		write_atomic($down, 'from master');
		my $session = sub { planned($root, { 'up.txt' => entry('pushed') }) };
		my $put = { cmd => 'put', p => 'up.txt', %{ entry('pushed') } };
		my $enoent = do { local $! = ENOENT; "$!" };

		my @cases = (
			[ unplanned   => [ [ { cmd => 'get', p => 'nope' } ] ], "Read of unplanned path 'nope'" ],
			[ unplanned   => [ [ { cmd => 'mkdir' } ] ], "Directory creation of unplanned path ''" ],
			[ not_planned => [ [ { %{$put}, p => 'down.txt' } ] ], "Write of 'down.txt' is not in the plan" ],
			[ not_planned => [ [ { cmd => 'del', p => 'up.txt' } ] ], "Deletion of 'up.txt' is not in the plan" ],
			[ bad_field   => [ [ { cmd => 'get', p => 'down.txt', off => $SERVE{past_end} } ] ], "Bad 'off' for 'down.txt'" ],
			[ bad_field   => [ [ { cmd => 'get', p => 'down.txt', max => 'all' } ] ], "Bad 'max' for 'down.txt'" ],
			[ bad_field   => [ [ { %{$put}, h => 'zz' } ] ], "Bad 'h' for 'up.txt'" ],
			[ bad_field   => [ [ { %{$put}, mode => '-1' } ] ], "Bad 'mode' for 'up.txt'" ],
			[ bad_field   => [ [ { cmd => 'ack', p => 'down.txt', h => 'zz' } ] ], "Bad 'h' for 'down.txt'" ],
			[ bad_ack     => [ [ { cmd => 'ack', p => 'down.txt', deleted => 1 } ] ], "Ack for 'down.txt' does not match its planned action" ],
			[ busy        => [ [ $put ], [ $put ] ], "Already receiving 'up.txt'" ],
			[ no_put      => [ [ { cmd => 'chunk', p => 'up.txt' }, 'pushed' ] ], "Data for 'up.txt' without a put" ],
			[ no_put      => [ [ { cmd => 'chunk_end', p => 'up.txt' } ] ], "Data for 'up.txt' without a put" ],
			[ too_large   => [ [ $put ], [ { cmd => 'chunk', p => 'up.txt' }, random_bytes($App::FileSync::Constants::MAX_CHUNK_BYTES + 1) ] ],
				"Chunk for 'up.txt' is too large" ],
			[ overflow    => [ [ $put ], [ { cmd => 'chunk', p => 'up.txt' }, 'pushed!' ] ], "Upload of 'up.txt' is larger than announced" ],
			[ hash_mismatch => [ put_steps('up.txt', 'pushed', h => Digest::SHA::sha256_hex('other!')) ],
				"Hash mismatch for 'up.txt': expected " . Digest::SHA::sha256_hex('other!') . ', got ' . Digest::SHA::sha256_hex('pushed') ],
			[ size_mismatch => [ [ { %{$put}, h => Digest::SHA::sha256_hex('push') } ], [ { cmd => 'chunk', p => 'up.txt' }, 'push' ],
				[ { cmd => 'chunk_end', p => 'up.txt' } ] ], "Size mismatch for 'up.txt': expected 6, got 4" ],
			[ no_delta    => [ [ { cmd => 'dlit', p => 'up.txt' }, 'x' ] ], "Delta data for 'up.txt' without a delta" ],
			[ no_delta    => [ [ $put ], [ { cmd => 'delta_end', p => 'up.txt' } ] ], "Delta data for 'up.txt' without a delta" ],
			[ bad_copy    => [ [ { %{$put}, cmd => 'delta' } ], [ { cmd => 'dcopy', p => 'up.txt', off => 0, len => 1 } ] ],
				"Delta copy outside 'up.txt'" ],
			[ bad_signature => [ [ { cmd => 'dsig', p => 'down.txt', n => 0, b => $SERVE{bad_block} } ] ], "Bad signature for 'down.txt'" ],
			[ no_signature  => [ [ { cmd => 'dop', p => 'down.txt' } ] ], "Delta read for 'down.txt' without a signature" ],
			[ unfinished  => [ [ { cmd => 'done' } ] ], 'Session ended before all actions completed: down.txt, up.txt' ],
		);
		for my $case (@cases) {
			my ($state, $steps, $text) = @{$case};
			is(refused($session->(), @{$steps}), $text, "server.$state");
		}
		ok(!grep({ /\Q$CONFIG{temp_prefix}\E/ } @{ list_dir($master) }), 'every abandoned upload was discarded');

		# The file a get names changes under the session.
		my $vanish = $session->();
		unlink $down;
		is(refused($vanish, [ { cmd => 'get', p => 'down.txt' } ]), "Cannot stat down.txt: $enoent", 'server.cannot_stat');
		write_atomic(File::Spec->catfile($master, 'file.txt'), 'f');
		my $swap = $session->();
		unlink File::Spec->catfile($master, 'file.txt');
		make_path(File::Spec->catdir($master, 'file.txt'));
		is(refused($swap, [ { cmd => 'get', p => 'file.txt' } ]), "Cannot send 'file.txt': not a regular file", 'server.not_file');
		my %seen;
		covered(map { "Server::session/server.$_" } (grep { !$seen{$_}++ } map { $_->[0] } @cases), 'cannot_stat', 'not_file');
	};

	# A conflict the client wins: the master's copy is kept under the
	# planned loser name before the client's version replaces it.
	subtest 'conflicts' => sub {
		my ($root, $store, $master) = server_repo(ignore => [ '*.keep' ]);
		my $a_txt = File::Spec->catfile($master, 'a.txt');
		write_atomic($a_txt, 'master');
		set_mtime($a_txt, $SERVE{old});
		$store->save_base($SERVE{client}, { 'a.txt' => entry('v0') });
		my $conflict = sub { planned($root, { 'a.txt' => entry('client', $SERVE{new}) }) };

		my $session = $conflict->();
		# The loser name carries the session's time, so each session's own is used.
		my $loser = $session->{actions}{'a.txt'}{loser_name};
		is_deeply([ @{ $session->{actions}{'a.txt'} }{qw(a winner)} ], [ 'conflict', 'client' ], 'the client wins');
		is(refused($session, [ { cmd => 'put', p => 'a.txt', %{ entry('client', $SERVE{new}) }, conflict_name => 'wrong' } ]),
			"Conflict copy of 'a.txt' must be named '$loser'", 'server.conflict_name');
		covered('Server::session/server.conflict_name');

		SKIP: {
			skip_states('permissions are not enforced here', 1, 'Server::session/server.conflict_move') unless $CAN_DENY;
			$session = $conflict->();
			$loser = $session->{actions}{'a.txt'}{loser_name};
			chmod $CONFIG{read_only}, $master;
			like(refused($session, put_steps('a.txt', 'client', m => $SERVE{new})), qr/\ACannot preserve a\.txt as \Q$loser\E: \S/,
				'server.conflict_move');
			chmod $CONFIG{writable}, $master;
			covered('Server::session/server.conflict_move');
		}

		$session = $conflict->();
		$loser = $session->{actions}{'a.txt'}{loser_name};
		exchange($session, @{$_}) for put_steps('a.txt', 'client', m => $SERVE{new}, conflict_name => $loser);
		is(exchange($session, { cmd => 'done' })->{summary}{conflicts}, 1, 'a conflict, resolved');
		ended($session);
		is(read_text($a_txt), 'client', "the client's version is in place");
		is(read_text(File::Spec->catfile($master, $loser)), 'master', "the master's is kept as the loser");
		is(journal_events($store)->[-1]{exit}, 3, 'the session is journalled with exit 3 (warnings)');

		# Merge only plans safe, distinct, unused loser names, so these
		# three are reached by a plan that breaks those rules.
		write_atomic(File::Spec->catfile($master, 'x.keep'), 'ignored, so not in the index');
		for my $case ([ conflict_unsafe => '../x', 'Unsafe conflict name: parent path component' ],
			[ conflict_same => 'b.txt', "Conflict name for 'b.txt' is the same as the path" ],
			[ conflict_exists => 'x.keep', 'Conflict copy already exists: x.keep' ]) {
			my ($state, $name, $text) = @{$case};
			my $path = $state eq 'conflict_same' ? 'b.txt' : 'a.txt';
			my $guard = mock_scoped 'App::FileSync::Merge::plan' => sub {
				return { actions => [ { p => $path, a => 'conflict', winner => 'client', loser_name => $name } ], deletions => 0, conflicts => 1, warnings => [] };
			};
			is(refused(planned($root, {}), put_steps($path, 'client')), $text, "server.$state");
		}
		covered(map { "Server::session/server.$_" } qw(conflict_unsafe conflict_same conflict_exists));
	};
};

# ============================================================================
# App::FileSync::Client
# ============================================================================

# A client session needs a server, so these tests use TestSync's temporary
# server, client tree and home, and talk to a real filesync-server over the
# local transport.  TestSync points the environment at its own home; each
# subtest keeps that change to itself.
require TestSync;

Readonly my %CLIENT => (
	t0        => 1_700_000_000,
	later     => 10,
	newer     => 20,
	one_sync  => 1,
	keep_all  => 0,
	nowhere   => '/nonexistent/filesync-root',
);

Readonly my @CLIENT_ENV => qw(FILESYNC_HOME FILESYNC_CONFIG FILESYNC_SETTINGS);

# client_for($env, %opts): a Client for the env's repo, with a recording logger.
sub client_for {
	my ($env, %opts) = @_;

	my $name = delete $opts{name} // 'docs';
	my $config = delete $opts{config} // App::FileSync::Config::load_client($env->{config_path});
	return App::FileSync::Client->new(config => $config, name => $name, opts => \%opts, logger => Test::Unit::Logger->new);
}

# edit_config($env, $code): change the env's client configuration on disk.
sub edit_config {
	my ($env, $code) = @_;

	my $config = App::FileSync::Config::load_client($env->{config_path});
	$code->($config);
	App::FileSync::Config::save_client($config, $env->{config_path});
	return $config;
}

subtest 'Client::new' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $env = TestSync->new_env();
	my $config = App::FileSync::Config::load_client($env->{config_path});

	my ($client) = keeps_globals('Client->new', sub { client_for($env) });
	isa_ok($client, 'App::FileSync::Client');
	isa_ok(App::FileSync::Client->new(config => $config, name => 'docs')->{logger}, 'Log::Abstraction', 'without a logger, one from the settings');
	covered('Client::new/object');

	is(error_of(sub { App::FileSync::Client->new(name => 'docs') }), 'Client: no config', 'client.no_config');
	covered('Client::new/client.no_config');
	is(error_of(sub { App::FileSync::Client->new(config => $config, name => '../x') }), "Client: bad repo name '../x'", 'client.bad_name');
	is(error_of(sub { App::FileSync::Client->new(config => $config) }), 'Client: missing repo name', '... or none');
	covered('Client::new/client.bad_name');
};

subtest 'Client::sync' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $env = TestSync->new_env();
	$env->write_file('client', 'up.txt', "up\n", $CLIENT{t0});
	$env->write_file('server', 'down.txt', "down\n", $CLIENT{t0});

	my ($dry) = keeps_globals('sync dry run', sub { client_for($env, dry_run => 1)->sync });
	is_deeply([ @{$dry}{qw(ok exit dry_run)} ], [ 1, 0, 1 ], 'dry run: ok, exit 0, dry_run');
	is_deeply([ sort map { "$_->{a} $_->{p}" } @{ $dry->{actions} } ], [ 'pull down.txt', 'push up.txt' ], '... with the planned actions');
	ok(!$env->exists_in('server', 'up.txt'), '... and nothing done');
	covered('Client::sync/dry_run');

	my ($result) = keeps_globals('sync', sub { client_for($env)->sync });
	returns_ok($result, {
		type => 'hashref',
		schema => {
			repo     => { type => 'string' },
			ok       => { type => 'integer', memberof => [ 0, 1 ] },
			exit     => { type => 'integer', memberof => [ 0, 2, 3 ] },
			summary  => { type => 'hashref', optional => 1 },
			warnings => { type => 'arrayref', optional => 1 },
			stats    => { type => 'hashref', optional => 1 },
		},
	}, 'the documented result');
	is_deeply([ @{$result}{qw(repo ok exit)} ], [ 'docs', 1, 0 ], 'ok, exit 0');
	is_deeply([ @{ $result->{summary} }{qw(pulled pushed)} ], [ 1, 1 ], '... one each way');
	is($env->read_file('server', 'up.txt'), "up\n", 'the push reached the master');
	is($env->read_file('client', 'down.txt'), "down\n", 'the pull reached the tree');
	covered('Client::sync/result');

	# A conflict the client wins is a warning: exit 3.
	$env->write_file('server', 'up.txt', "server\n", $CLIENT{t0} + $CLIENT{later});
	$env->write_file('client', 'up.txt', "client\n", $CLIENT{t0} + $CLIENT{newer});
	my $warned = client_for($env)->sync;
	is_deeply([ @{$warned}{qw(ok exit)} ], [ 1, 3 ], 'a conflict: exit 3');
	like($warned->{warnings}[0], qr/\Aup\.txt: changed on both test-1 and the master; /, '... with the warning');
	covered('Client::sync/warnings');

	my $lock = App::FileSync::Lock::acquire(path => File::Spec->catfile($env->{home}, 'locks', 'docs.lock'), nonblock => 1);
	is_deeply(client_for($env)->sync, { repo => 'docs', ok => 0, exit => 2, locked => 1, error => "Another filesync run holds the lock for 'docs'" },
		'another run here holds the lock: exit 2, not an error');
	close $lock;
	covered('Client::sync/locked_here');

	my $store = App::FileSync::Store->new(root => $env->{server}, repo => 'docs');
	my $server_lock = $store->acquire_lock;
	my $busy = client_for($env)->sync;
	is_deeply([ @{$busy}{qw(ok exit locked error)} ], [ 0, 2, 1, "Another sync session holds the lock for repo 'docs'" ],
		'a session on the server holds its lock: the same');
	close $server_lock;
	covered('Client::sync/locked_server');

	my $runs = client_for($env)->log->{runs};
	is(scalar(grep { $_->{locked} } @{$runs}), 2, 'each attempt is in the run log, refusals included');
};

subtest 'Client::sync refusals' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $env = TestSync->new_env();
	my $config_path = $env->{config_path};

	is(error_of(sub { client_for($env, name => 'nope')->sync }), "No repo 'nope' in $config_path", 'client.no_repo');
	covered('Client::sync/client.no_repo');

	my $marker = File::Spec->catfile($env->{client}, '.filesync-root');
	unlink $marker;
	is(error_of(sub { client_for($env)->sync }), "Sync root $env->{client} has no .filesync-root marker (unmounted drive?); refusing to sync",
		'client.no_marker');
	covered('Client::sync/client.no_marker');
	my $failed = client_for($env)->log->{runs}[-1];
	is_deeply([ @{$failed}{qw(exit error)} ], [ 1, "Sync root $env->{client} has no .filesync-root marker (unmounted drive?); refusing to sync" ],
		'a failed run is recorded, with exit 1 and the error');
	covered('Client::sync/recorded');
	write_atomic($marker, '');

	my $moved = edit_config($env, sub { $_[0]{repos}{docs}{root} = $CLIENT{nowhere} });
	is(error_of(sub { client_for($env, config => $moved)->sync }), "Sync root for 'docs' is not a directory: $CLIENT{nowhere}", 'client.bad_root');
	covered('Client::sync/client.bad_root');
	edit_config($env, sub { $_[0]{repos}{docs}{root} = $env->{client} });

	my $anonymous = App::FileSync::Config::load_client($config_path);
	delete $anonymous->{client_id};
	is(error_of(sub { client_for($env, config => $anonymous)->sync }), 'No client_id in the client configuration', 'client.no_client_id');
	covered('Client::sync/client.no_client_id');

	my $stranger = App::FileSync::Config::load_client($config_path);
	$stranger->{client_id} = 'stranger';
	is(error_of(sub { client_for($env, config => $stranger)->sync }),
		"Server refused the session: Client 'stranger' is not allowed on repo 'docs'", 'client.refused');
	covered('Client::sync/client.refused');

	# The server's deletion guard refuses the plan: client.req.plan.
	my $guarded = TestSync->new_env(max_deletes => 1);
	$guarded->write_file('client', $_, $_, $CLIENT{t0}) for 'a.txt', 'b.txt';
	client_for($guarded)->sync;
	unlink map { $guarded->client_path($_) } 'a.txt', 'b.txt';
	my $limit = App::FileSync::Merge::check_delete_limit(deletions => 2, base_size => 2, max_deletes => 1,
		max_delete_percent => $App::FileSync::Constants::MAX_DELETE_PERCENT, force => 0);
	is(error_of(sub { client_for($guarded)->sync }), $limit, 'client.req: the server rejected a step');
	is(client_for($guarded, force => 1)->sync->{summary}{deleted}, 2, '--force lets it through');
	covered('Client::sync/client.req');
};

subtest 'Client::sync transfer and tree errors' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $env = TestSync->new_env();
	$env->write_file('server', 'p.txt', "pulled\n", $CLIENT{t0});

	# Corrupt what arrives: the client must notice before it keeps the file.
	{
		my $read_data = \&App::FileSync::Protocol::read_data;
		my $guard = mock_scoped 'App::FileSync::Protocol::read_data' => sub {
			my $bytes = $read_data->(@_);
			return length $bytes ? 'X' . substr($bytes, 1) : $bytes;
		};
		my $expected = Digest::SHA::sha256_hex("pulled\n");
		like(error_of(sub { client_for($env)->sync }), qr/\AHash mismatch while copying p\.txt: expected \Q$expected\E, got [0-9a-f]{64}\z/,
			'client.hash_mismatch');
		ok(!$env->exists_in('client', 'p.txt'), '... and the file is not kept');
		covered('Client::sync/client.hash_mismatch');
	}

	SKIP: {
		skip_states('no symlinks on Windows', 1, 'Client::sync/client.symlink') if $^O eq $CONFIG{win32};
		$env->write_file('server', 'sub/f.txt', "f\n", $CLIENT{t0});
		symlink tempdir(DIR => $SCRATCH), File::Spec->catdir($env->{client}, 'sub');
		my $link = File::Spec->catdir($env->{client}, 'sub');
		is(error_of(sub { client_for($env)->sync }), "Refusing to go through symlinked directory $link", 'client.symlink');
		unlink $link;
		covered('Client::sync/client.symlink');
	}

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Client::sync/client.unreadable_delete') unless $CAN_DENY;
		$env->write_file('client', 'dark/f.txt', "f\n", $CLIENT{t0});
		client_for($env)->sync;
		my $dark = File::Spec->catdir($env->{client}, 'dark');
		chmod 0, $dark;
		like(error_of(sub { client_for($env)->sync }),
			qr/\ARefusing to delete 'dark\/f\.txt' from the server: 'dark' could not be read here \(.+\), so it only looks deleted; fix its permissions and sync again\z/,
			'client.unreadable_delete');
		chmod $CONFIG{writable}, $dark;
		ok($env->exists_in('server', 'dark/f.txt'), '... and the master keeps it');
		covered('Client::sync/client.unreadable_delete');
	}
};

subtest 'Client::log' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $env = TestSync->new_env();
	my $client = client_for($env);
	$client->sync;
	$env->write_file('server', 'a.txt', "server\n", $CLIENT{t0} + $CLIENT{later});
	$env->write_file('client', 'a.txt', "client\n", $CLIENT{t0} + $CLIENT{newer});
	$client->sync;
	$client->sync;

	my ($log) = keeps_globals('log', sub { $client->log });
	is_deeply([ @{$log}{qw(repo path)} ], [ 'docs', $client->log_path ], 'repo and path');
	is_deeply([ map { $_->{exit} } @{ $log->{runs} } ], [ 0, 3, 0 ], 'every run, oldest first');
	covered('Client::log/runs');

	is_deeply([ map { $_->{exit} } @{ $client->log(exits => 3)->{runs} } ], [ 3 ], 'a lone exit code');
	is_deeply($client->log(exits => [ 0 ])->{exits}, [ 0 ], '... and the filter is reported');
	is_deeply([ map { $_->{exit} } @{ $client->log(warnings => 1)->{runs} } ], [ 3 ], 'warnings');
	is(scalar @{ $client->log(limit => 1)->{runs} }, 1, 'limit');
	is_deeply($client->log(since => time + 86_400)->{runs}, [], 'since, after them all');
	is(scalar @{ $client->log(until => time + 86_400)->{runs} }, 3, 'until, after them all');
	is_deeply($client->log(exits => 3, limit => 5)->{runs}[0]{exit}, 3, 'the filters apply before the limit');
	covered('Client::log/filters');

	open my $fh, '>>', $client->log_path;
	print {$fh} '{"ts":1,"exit"';
	close $fh;
	is(scalar @{ $client->log->{runs} }, 3, 'a torn final line is skipped');
	covered('Client::log/torn_line');

	is(error_of(sub { $client->log(since => 'soon') }), "Bad --since 'soon' (use YYYY-MM-DD or an epoch)", 'when.bad');
	covered('Client::log/when.bad');

	SKIP: {
		skip_states('permissions are not enforced here', 1, 'Client::log/io.read') unless $CAN_DENY;
		chmod 0, $client->log_path;
		my $path = $client->log_path;
		like(error_of(sub { $client->log }), qr/\ACannot read \Q$path\E: \S/, 'io.read');
		chmod $CONFIG{file_mode}, $path;
		covered('Client::log/io.read');
	}
};

subtest 'Client::verify' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $env = TestSync->new_env();
	$env->write_file('client', 'a.txt', "aaa\n", $CLIENT{t0});
	my $client = client_for($env);
	$client->sync;

	my ($report) = keeps_globals('verify', sub { $client->verify });
	is_deeply([ @{$report}{qw(repo ok)} ], [ 'docs', 1 ], 'a synced tree has not drifted');
	$env->write_file('client', 'a.txt', "AAA\n", $CLIENT{t0});
	is($client->verify->{ok}, 1, 'a change keeping size and mtime passes a shallow verify');
	is_deeply([ map { $_->{p} } @{ $client->verify(deep => 1)->{modified} } ], [ 'a.txt' ], '... but not a deep one');
	covered('Client::verify/report');

	unlink File::Spec->catfile($env->{client}, '.filesync-root');
	is(error_of(sub { $client->verify }), "Sync root $env->{client} has no .filesync-root marker (unmounted drive?); refusing to sync", 'client.no_marker');
	covered('Client::verify/client.no_marker');
	my $moved = edit_config($env, sub { $_[0]{repos}{docs}{root} = $CLIENT{nowhere} });
	is(error_of(sub { client_for($env, config => $moved)->verify }), "Sync root for 'docs' is not a directory: $CLIENT{nowhere}", 'client.bad_root');
	covered('Client::verify/client.bad_root');
};

subtest 'Client::restore' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $env = TestSync->new_env();
	$env->write_file('client', 'g.txt', "gone\n", $CLIENT{t0});
	my $client = client_for($env);
	$client->sync;
	unlink $env->server_path('g.txt');
	$client->sync;
	ok(!$env->exists_in('client', 'g.txt'), 'a deletion on the master moved the local copy to the trash');

	my ($listed) = keeps_globals('restore list', sub { $client->restore(path => 'g.txt', list => 1) });
	is_deeply([ @{$listed}{qw(repo path)} ], [ 'docs', 'g.txt' ], 'list: repo and path');
	is(scalar @{ $listed->{versions} }, 1, '... and the versions');
	covered('Client::restore/list');

	my ($restored) = keeps_globals('restore', sub { $client->restore(path => 'g.txt') });
	is_deeply([ @{$restored}{qw(repo path to)} ], [ 'docs', 'g.txt', $env->client_path('g.txt') ], 'into the sync root by default');
	is($env->read_file('client', 'g.txt'), "gone\n", '... with its contents');
	ok(-e $restored->{from}, 'the trash entry is kept');
	my $out = tempdir(DIR => $SCRATCH);
	is($client->restore(path => 'g.txt', to => $out)->{to}, File::Spec->catfile($out, 'g.txt'), 'or into to');
	covered('Client::restore/restored');

	# Releases before 0.001.1 kept one trash for every repo.
	my $legacy = File::Spec->catdir($env->{home}, 'trash');
	my $old = make_tree(tempdir(DIR => $SCRATCH), 'old.txt' => 'from an old release');
	App::FileSync::Trash::move_to_trash(root => $legacy, src => File::Spec->catfile($old, 'old.txt'), rel => 'old.txt', epoch => $CONFIG{day_epoch});
	is($client->restore(path => 'old.txt')->{to}, $env->client_path('old.txt'), 'a version in the shared trash of old releases is found');
	covered('Client::restore/legacy');

	is(error_of(sub { $client->restore(path => '../x') }), "Unsafe path '../x': parent path component", 'client.unsafe');
	covered('Client::restore/client.unsafe');
	my $trash = File::Spec->catdir($env->{home}, 'trash', 'repos', 'docs');
	is(error_of(sub { $client->restore(path => 'never.txt') }), "No trashed version of 'never.txt' for repo 'docs' in $trash", 'client.no_versions');
	covered('Client::restore/client.no_versions');
	my $there = $env->client_path('g.txt');
	is(error_of(sub { $client->restore(path => 'g.txt') }), "Refusing to overwrite $there; move it aside or use --to DIR", 'client.exists');
	covered('Client::restore/client.exists');
	{
		my $plain = File::Spec->catfile($out, 'plain');
		write_atomic($plain, '');
		my $guard = mock_scoped 'App::FileSync::Client::ensure_dir' => sub { $_[0] };
		is(error_of(sub { $client->restore(path => 'g.txt', to => $plain) }), "Restore target $plain is not a directory", 'client.not_dir');
		covered('Client::restore/client.not_dir');
	}
};

subtest 'Client snapshots' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $plain = TestSync->new_env();
	is(error_of(sub { client_for($plain)->snapshot_create }), "Repo 'docs' is a client, not a replica; only a replica keeps snapshots",
		'client.not_replica');
	covered('Client::snapshot_create/client.not_replica');

	my $env = TestSync->new_env(role => 'replica');
	$env->write_file('server', 's.txt', "snap\n", $CLIENT{t0});
	my $replica = client_for($env);
	$replica->sync;

	my ($made) = keeps_globals('snapshot_create', sub { $replica->snapshot_create(keep => $CLIENT{keep_all}) });
	is_deeply([ @{$made}{qw(repo ok exit created keep)} ], [ 'docs', 1, 0, 1, 0 ], 'created, keeping all');
	is_deeply($made->{pruned}, [], '... and nothing pruned');
	is($replica->snapshot_create->{created}, 0, 'one a day');
	covered('Client::snapshot_create/created');

	my ($list) = keeps_globals('snapshot_list', sub { $replica->snapshot_list });
	is($list->{repo}, 'docs', 'snapshot_list: the repo');
	is_deeply([ map { $_->{date} } @{ $list->{snapshots} } ], [ $made->{date} ], '... and its snapshots');
	covered('Client::snapshot_list/snapshots');
	is(error_of(sub { client_for($env, name => 'nope')->snapshot_list }), "No repo 'nope' in $env->{config_path}", 'client.no_repo');
	covered('Client::snapshot_list/client.no_repo');

	unlink $env->client_path('s.txt');
	my ($back) = keeps_globals('snapshot_restore', sub { $replica->snapshot_restore(date => $made->{date}) });
	is_deeply([ @{$back}{qw(repo ok exit into_root)} ], [ 'docs', 1, 0, 1 ], 'restored into the root');
	is($env->read_file('client', 's.txt'), "snap\n", '... rolling the replica back');
	covered('Client::snapshot_restore/restored');

	my $lock = App::FileSync::Lock::acquire(path => File::Spec->catfile($env->{home}, 'locks', 'docs.lock'), nonblock => 1);
	is_deeply([ @{ $replica->snapshot_create }{qw(ok exit locked)} ], [ 0, 2, 1 ], 'snapshot_create: exit 2 while another run holds the lock');
	covered('Client::snapshot_create/locked');
	is_deeply([ @{ $replica->snapshot_restore(date => $made->{date}) }{qw(ok exit locked)} ], [ 0, 2, 1 ], 'snapshot_restore: the same');
	covered('Client::snapshot_restore/locked');
	close $lock;
};

subtest 'Client::cache_path, log_path and cache' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $env = TestSync->new_env();
	my $client = client_for($env);

	is((keeps_globals('cache_path', sub { $client->cache_path }))[0], File::Spec->catfile($env->{home}, 'cache', 'docs.json'), 'HOME/cache/NAME.json');
	is((keeps_globals('log_path', sub { $client->log_path }))[0], File::Spec->catfile($env->{home}, 'logs', 'docs.jsonl'), 'HOME/logs/NAME.jsonl');
	covered('Client::paths/cache_log');
	{
		local $ENV{FILESYNC_HOME};
		local $ENV{HOME};
		local $ENV{USERPROFILE};
		is(error_of(sub { $client->cache_path }), 'Cannot determine your home directory; set FILESYNC_HOME', 'config.no_home');
		covered('Client::paths/config.no_home');
	}

	is_deeply((keeps_globals('cache', sub { $client->cache }))[0], { entries => {} }, 'no cache yet: empty');
	write_atomic($client->cache_path, '{damaged');
	is_deeply($client->cache, { entries => {} }, 'a damaged cache: empty');
	write_atomic($client->cache_path, '{"entries":[]}');
	is_deeply($client->cache->{entries}, {}, 'entries that are not a hash: empty');
	covered('Client::cache/empty');

	$env->write_file('client', 'a.txt', "a\n", $CLIENT{t0});
	$client->sync;
	ok($client->cache->{entries}{'a.txt'}, 'after a sync: the base');
	covered('Client::cache/entries');
};

# ============================================================================
# App::FileSync::CLI
# ============================================================================

# The three programs run in this process, with standard input, output and
# error redirected to files, so each run's exit code and exact text can be
# checked (and mocks apply).  Errors are logged to standard error as
# "ERROR: text"; cli_error returns the last one.
Readonly my %CLI => (
	fatal      => 1,
	locked     => 2,
	drift      => 4,
	error_line => qr/^ERROR: (.*)$/m,
	nowhere    => '/nonexistent/known_hosts',
);

# cli_run_with($input, $run, @args): run App::FileSync::CLI::$run(@args)
# with standard input from the file $input (or left alone when undef).
# Returns ($exit, $stdout, $stderr).
sub cli_run_with {
	my ($input, $run, @args) = @_;

	my $dir = tempdir(DIR => $SCRATCH);
	my ($out, $err) = map { File::Spec->catfile($dir, $_) } 'out', 'err';
	open my $saved_out, '>&', \*STDOUT;
	open my $saved_err, '>&', \*STDERR;
	open my $saved_in, '<&', \*STDIN;
	# Reopening a standard handle keeps its old PerlIO layers (Perl dup2s the
	# new file onto the descriptor), so a ":raw" in the open is lost and Windows
	# still writes CRLF.  binmode afterwards is what takes the :crlf off.
	open STDOUT, '>', $out;
	open STDERR, '>', $err;
	binmode STDOUT;
	binmode STDERR;
	open STDIN, '<&', $input if ref $input;
	open STDIN, '<', $input if defined $input && !ref $input;
	# No eval: run_* trap every error themselves, and an eval here would hide
	# whether they leave $@ alone.
	my $exit = App::FileSync::CLI->can($run)->(@args);
	open STDOUT, '>&', $saved_out;
	open STDERR, '>&', $saved_err;
	open STDIN, '<&', $saved_in;
	return ($exit, read_text($out), read_text($err));
}

# cli_run($run, @args): the same, with standard input left alone.
sub cli_run { return cli_run_with(undef, @_) }

# cli_error($run, @args): the error a failing run logged, provided it
# exited 1; otherwise a description, so the caller's "is" shows the outcome.
sub cli_error {
	my ($exit, $out, $err) = cli_run(@_);
	my @errors = $err =~ /$CLI{error_line}/g;
	return ($exit == $CLI{fatal} && @errors) ? $errors[-1] : "exit $exit, stderr: $err";
}

subtest 'CLI::run_client' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $env = TestSync->new_env();
	$env->write_file('client', 'a.txt', "a\n", $CLIENT{t0});

	my ($exit, $out) = keeps_globals('run_client', sub { cli_run('run_client', 'sync') });
	is($exit, 0, 'a good sync exits 0');
	ok($env->exists_in('server', 'a.txt'), '... having synced');
	is((cli_run('run_client', 'version'))[0], 0, 'version exits 0');
	like((cli_run('run_client'))[1], qr/\S/, 'no command: the help, on standard output');
	covered('CLI::run_client/0');

	is(cli_error('run_client', 'bogus'), "Unknown command 'bogus' (try: filesync help)", 'cli.unknown_command: exit 1');
	covered('CLI::run_client/1', 'CLI::messages/cli.unknown_command');
	is(cli_error('run_client', 'snapshot', 'bogus'), "Unknown snapshot command 'bogus' (try: filesync help)", 'cli.unknown_snapshot');
	covered('CLI::messages/cli.unknown_snapshot');
	is(cli_error('run_client', 'sync', '--bogus'), 'Usage: filesync sync [--repo NAME] [--dry-run] [--force]', 'cli.usage');
	covered('CLI::messages/cli.usage');
	is(cli_error('run_client', 'sync', 'extra', 'words'), 'sync: unexpected arguments: extra words', 'cli.unexpected');
	covered('CLI::messages/cli.unexpected');
	is(cli_error('run_client', 'sync', '--repo', 'nope'), "No repo 'nope' in the configuration", 'cli.no_repo');
	covered('CLI::messages/cli.no_repo');

	# Commands pass their own exit codes through.
	$env->write_file('client', 'a.txt', "a different size\n", $CLIENT{t0});
	is((cli_run('run_client', 'verify'))[0], $CLI{drift}, 'verify finds drift: exit 4');
	my $lock = App::FileSync::Lock::acquire(path => File::Spec->catfile($env->{home}, 'locks', 'docs.lock'), nonblock => 1);
	is((cli_run('run_client', 'sync'))[0], $CLI{locked}, 'another run holds the lock: exit 2');
	close $lock;
	covered('CLI::run_client/passthrough');

	edit_config($env, sub { $_[0]{repos}{other} = { %{ $_[0]{repos}{docs} } } });
	is(cli_error('run_client', 'restore', 'a.txt'), 'restore: --repo is required when several repos are configured', 'cli.need_repo');
	covered('CLI::messages/cli.need_repo');
	edit_config($env, sub { $_[0]{repos} = {} });
	is(cli_error('run_client', 'sync'), 'No repos configured; run filesync init first', 'cli.no_repos');
	covered('CLI::messages/cli.no_repos');
};

subtest 'CLI::run_client init' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	my $env = TestSync->new_env();
	my $config = File::Spec->catfile(tempdir(DIR => $SCRATCH), 'config.json');
	my $root = File::Spec->catdir(tempdir(DIR => $SCRATCH), 'tree');
	my @base = ('init', '--config', $config, '--repo', 'notes', '--root', $root);
	my @local = (@base, '--server-root', $env->{server});

	is(cli_error('run_client', 'init', '--config', $config, '--repo', 'notes'), 'init: --root is required', 'cli.required');
	covered('CLI::messages/cli.required');

	my @cases = (
		[ bad_id           => [ @local, '--repo', '../x' ],             "init: bad repo name '../x'" ],
		[ bad_id           => [ @local, '--id', 'a b' ],                "init: bad client id 'a b'" ],
		[ bad_role         => [ @local, '--role', 'admin' ],            "init: bad role 'admin'" ],
		[ bad_mode         => [ @local, '--snapshot-mode', 'fast' ],    "init: bad snapshot mode 'fast' (want hardlink or copy)" ],
		[ bad_transport    => [ @local, '--transport', 'ftp' ],         "init: unknown transport 'ftp'" ],
		[ need_server_root => [ @base, '--transport', 'local' ],        'init: the local transport needs --server-root' ],
		[ need_server      => [ @base ],                                'init: the ssh transport needs --server' ],
		[ bad_server       => [ @base, '--server', 'a b' ],             "init: bad server 'a b' (want user\@host or host)" ],
		[ no_known_hosts   => [ @base, '--server', 'host', '--known-hosts', $CLI{nowhere} ], "init: --known-hosts does not exist: $CLI{nowhere}" ],
		[ accept_ssh_only  => [ @local, '--accept-host-key' ],          'init: --accept-host-key only applies to the ssh transport' ],
	);
	for my $case (@cases) {
		my ($state, $args, $text) = @{$case};
		is(cli_error('run_client', @{$args}), $text, "cli.init.$state");
	}
	ok(!-e $config, 'none of them wrote a configuration');
	my %seen;
	covered(map { "CLI::init/cli.init.$_" } grep { !$seen{$_}++ } map { $_->[0] } @cases);

	{
		my $file = File::Spec->catfile(tempdir(DIR => $SCRATCH), 'a-file');
		write_atomic($file, '');
		my $guard = mock_scoped 'App::FileSync::CLI::ensure_dir' => sub { $_[0] };
		is(cli_error('run_client', @base, '--root', $file, '--server-root', $env->{server}), "init: cannot use $file as a sync root", 'cli.init.bad_root');
		covered('CLI::init/cli.init.bad_root');
	}

	my ($exit, $out) = cli_run('run_client', @local, '--id', 'laptop');
	is($exit, 0, 'init exits 0');
	like($out, qr/\AInitialised repo 'notes'\n  client id: laptop\n/, 'and says what it did');
	my $saved = App::FileSync::Config::load_client($config);
	is_deeply([ $saved->{client_id}, @{ $saved->{repos}{notes} }{qw(transport role)} ], [ 'laptop', 'local', 'client' ], 'the configuration');
	ok(-e File::Spec->catfile($root, '.filesync-root'), 'the root has its marker');
	covered('CLI::init/cli.init.done');
};

subtest 'CLI::run_admin' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	TestSync->new_env();
	my $root = File::Spec->catdir(tempdir(DIR => $SCRATCH), 'root');

	my ($exit, $out) = keeps_globals('run_admin', sub { cli_run('run_admin', '--root', $root, 'repo', 'create', 'docs') });
	is($exit, 0, 'repo create exits 0');
	ok(-d File::Spec->catdir($root, 'master', 'docs'), '... having created the repo');
	is((cli_run('run_admin', "--root=$root", 'repo', 'list'))[0], 0, '--root=DIR works too');
	is((cli_run('run_admin'))[0], 0, 'no command: the help');
	covered('CLI::run_admin/0');

	is(cli_error('run_admin', '--root', $root, 'bogus'), "Unknown command 'bogus' (try: filesync-admin help)", 'unknown command: exit 1');
	covered('CLI::run_admin/1');
	is(cli_error('run_admin', '--root', $root, 'repo', 'bogus'), "Unknown repo command 'bogus'", 'cli.admin.unknown_verb');
	covered('CLI::messages/cli.admin.unknown_verb');
	is(cli_error('run_admin', '--root'), 'filesync-admin: --root needs a value', 'cli.admin.root_value');
	covered('CLI::messages/cli.admin.root_value');
};

subtest 'CLI::run_server' => sub {
	local @ENV{@CLIENT_ENV} = @ENV{@CLIENT_ENV};
	local $ENV{SSH_ORIGINAL_COMMAND};
	local $ENV{FILESYNC_ALLOW_TTY};
	my $env = TestSync->new_env();
	my @pinned = ('--root', $env->{server}, '--repo', 'docs', '--client', 'test-1', '--role', 'client');

	# A whole session, written in advance: the server reads each request
	# and writes its replies to standard output, whatever they say.
	my $dir = tempdir(DIR => $SCRATCH);
	my $script = sub {
		my ($name, @messages) = @_;
		my $path = File::Spec->catfile($dir, $name);
		open my $fh, '>', $path;
		my $conn = App::FileSync::Protocol->new(in => \*STDIN, out => $fh);
		$conn->send($_) for @messages;
		close $fh;
		return $path;
	};
	my %hello = (cmd => 'hello', proto => $App::FileSync::Constants::PROTOCOL_VERSION, client => 'test-1', repo => 'docs', role => 'client');
	my $good = $script->('good', \%hello, { cmd => 'manifest', entries => [] }, { cmd => 'plan' }, { cmd => 'done' });
	my ($exit, $out) = keeps_globals('run_server', sub { cli_run_with($good, 'run_server', @pinned) });
	is($exit, 0, 'a session that finished exits 0');
	like($out, qr/"summary"/, '... having replied on standard output');
	covered('CLI::run_server/0');

	my $bad = $script->('bad', { %hello, proto => $SERVE{bad_proto} });
	($exit, $out, my $err) = cli_run_with($bad, 'run_server', @pinned);
	is($exit, 1, 'a failed session exits 1');
	like($out, qr/Unsupported protocol version/, '... the client is told why');
	covered('CLI::run_server/1');

	my $server_error = sub { my ($exit, undef, $err) = cli_run_with($good, 'run_server', @_); my @e = $err =~ /$CLI{error_line}/g; return $exit == 1 ? $e[-1] : "exit $exit" };
	is($server_error->('--bogus'), 'Usage: filesync-server [--root DIR] --repo NAME --client ID --role client|replica [--proto 2]', 'cli.usage');
	is($server_error->('--root', $env->{server}, '--client', 'x', '--role', 'client'), 'filesync-server: --repo is required', 'cli.required');
	is($server_error->(@pinned, '--role', 'admin'), "filesync-server: bad role 'admin'", 'cli.server.bad_role');
	covered('CLI::run_server/cli.server.bad_role');
	is($server_error->(@pinned, '--proto', 1), "filesync-server: unsupported protocol '1'", 'cli.server.proto');
	covered('CLI::run_server/cli.server.proto');
	{
		local $ENV{SSH_ORIGINAL_COMMAND} = 'rm -rf /';
		is($server_error->(@pinned), "filesync-server: unexpected program 'rm' in the remote command", 'cli.server.forced');
		covered('CLI::run_server/cli.server.forced');
	}

	SKIP: {
		skip_states('no IO::Pty to make standard input a terminal', 1, 'CLI::run_server/cli.server.tty')
			if $^O eq $CONFIG{win32} || !eval { require IO::Pty; 1 };
		my $pty = IO::Pty->new;
		my ($tty_exit, undef, $tty_err) = cli_run_with($pty->slave, 'run_server', @pinned);
		is(($tty_err =~ /$CLI{error_line}/g)[-1] // "exit $tty_exit",
			'filesync-server speaks the sync protocol on stdin and is not for interactive use; it is the forced command in authorized_keys',
			'cli.server.tty');
		covered('CLI::run_server/cli.server.tty');
	}
};

# ==== MORE MODULES ====

# ============================================================================
# Ledger: every documented state must have been provoked above.
# ============================================================================

subtest 'API ledger' => sub {
	if (my @left = sort keys %LEDGER) {
		fail('documented states left untested');
		diag("untested: $_") for @left;
	} else {
		pass('every documented return state and message was tested');
	}
};

restore_all();
{
	local $SIG{__WARN__} = sub { };
	@FULL_HANDLES = ();
}

done_testing();
