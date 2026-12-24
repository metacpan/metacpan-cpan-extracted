# Bound surface

237 functions, grouped as in the
[`Git::Libgit2::FFI`](../lib/Git/Libgit2/FFI.pm) POD, which is where the
signatures, out-parameters and `*_free` pairings live. `*_options_init` is
always the non-deprecated spelling — libgit2 1.7 removed the `*_init_options`
variants.

**Library init / shutdown** — `git_libgit2_init`, `git_libgit2_shutdown`, `git_libgit2_version`, `git_libgit2_opts` (attached again as `git_libgit2_opts_int` and `git_libgit2_opts_str_str`: the C function is variadic, so one binding serves one vararg shape — `(int, string)` for `GIT_OPT_SET_SEARCH_PATH`, `(int, int)` for the millisecond network timeouts, which are libgit2 1.8 and newer, `(string, string)` for `GIT_OPT_SET_SSL_CERT_LOCATIONS`)

**Error** — `git_error_last`, `git_error_clear`

**Repository** — `git_repository_open`, `git_repository_open_ext`, `git_repository_init`, `git_repository_set_head`, `git_repository_head`, `git_repository_head_unborn`, `git_repository_head_detached`, `git_repository_workdir`, `git_repository_path`, `git_repository_is_bare`, `git_repository_free`, `git_repository_index`, `git_repository_config`, `git_repository_config_snapshot`, `git_repository_odb`

**Config** — `git_config_open_default`, `git_config_snapshot`, `git_config_get_string`, `git_config_get_bool`, `git_config_set_string`, `git_config_free`

**OID** — `git_oid_fromstr`, `git_oid_tostr`, `git_oid_cmp`

**Reference** — `git_reference_lookup`, `git_reference_name_to_id`, `git_reference_create`, `git_reference_create_matching`, `git_reference_delete`, `git_reference_remove`, `git_reference_target`, `git_reference_name`, `git_reference_type`, `git_reference_free`, `git_reference_iterator_new`, `git_reference_iterator_glob_new`, `git_reference_next`, `git_reference_next_name`, `git_reference_iterator_free`, `git_reference_name_is_valid`, `git_reference_peel`, `git_reference_symbolic_create`, `git_reference_symbolic_target`, `git_reference_symbolic_set_target`, `git_reference_set_target`, `git_reference_resolve`, `git_reference_shorthand`, `git_reference_is_branch`, `git_reference_is_remote`, `git_reference_is_tag`

**Object** — `git_object_lookup`, `git_object_lookup_prefix`, `git_object_id`, `git_object_type`, `git_object_free`

**Blob** — `git_blob_create_from_buffer`, `git_blob_lookup`, `git_blob_rawcontent`, `git_blob_rawsize`, `git_blob_is_binary`, `git_blob_free`

**Tree** — `git_tree_lookup`, `git_tree_entrycount`, `git_tree_entry_byindex`, `git_tree_entry_byname`, `git_tree_entry_name`, `git_tree_entry_id`, `git_tree_entry_filemode`, `git_tree_entry_type`, `git_tree_free`

**TreeBuilder** — `git_treebuilder_new`, `git_treebuilder_insert`, `git_treebuilder_remove`, `git_treebuilder_write`, `git_treebuilder_free`

**Commit** — `git_commit_lookup`, `git_commit_create`, `git_commit_message`, `git_commit_tree`, `git_commit_tree_id`, `git_commit_parentcount`, `git_commit_parent_id`, `git_commit_author`, `git_commit_committer`, `git_commit_id`, `git_commit_time`, `git_commit_time_offset`, `git_commit_summary`, `git_commit_free`

**Signature** — `git_signature_new`, `git_signature_now`, `git_signature_default`, `git_signature_free`

**Remote** — `git_remote_lookup`, `git_remote_create`, `git_remote_create_anonymous`, `git_remote_url`, `git_remote_name`, `git_remote_pushurl`, `git_remote_init_callbacks`, `git_remote_fetch`, `git_remote_push`, `git_fetch_options_init`, `git_push_options_init`, `git_remote_connect`, `git_remote_ls`, `git_remote_disconnect`, `git_remote_free`

**Credentials** — `git_credential_userpass_plaintext_new`, `git_credential_ssh_key_new`, `git_credential_ssh_key_from_agent`, `git_credential_default_new`, `git_credential_username_new`, `git_credential_free`

**Clone** — `git_clone_options_init`, `git_clone`

**Strarray** — `git_strarray_free`

**Revwalk** — `git_revwalk_new`, `git_revwalk_push`, `git_revwalk_push_head`, `git_revwalk_push_ref`, `git_revwalk_push_glob`, `git_revwalk_push_range`, `git_revwalk_hide`, `git_revwalk_hide_head`, `git_revwalk_hide_ref`, `git_revwalk_hide_glob`, `git_revwalk_next`, `git_revwalk_sorting`, `git_revwalk_reset`, `git_revwalk_simplify_first_parent`, `git_revwalk_free`

**Branch** — `git_branch_create`, `git_branch_lookup`, `git_branch_delete`, `git_branch_iterator_new`, `git_branch_next`, `git_branch_iterator_free`, `git_branch_name`, `git_branch_is_head`, `git_branch_move`

**Status** — `git_status_options_init`, `git_status_foreach`, `git_status_foreach_ext`, `git_status_file`

**Tag** — `git_tag_create`, `git_tag_create_from_buffer`, `git_tag_create_lightweight`, `git_tag_lookup`, `git_tag_delete`, `git_tag_list`, `git_tag_list_match`, `git_tag_target`, `git_tag_target_id`, `git_tag_message`, `git_tag_name`, `git_tag_tagger`, `git_tag_free`

**Diff** — `git_diff_options_init`, `git_diff_tree_to_tree`, `git_diff_tree_to_workdir`, `git_diff_tree_to_index`, `git_diff_index_to_workdir`, `git_diff_num_deltas`, `git_diff_get_delta`, `git_diff_free`

**Index** — `git_index_open`, `git_index_read`, `git_index_write`, `git_index_read_tree`, `git_index_write_tree`, `git_index_add_bypath`, `git_index_add_all`, `git_index_remove_bypath`, `git_index_clear`, `git_index_entrycount`, `git_index_get_byindex`, `git_index_find`, `git_index_find_prefix`, `git_index_free`

**Checkout** — `git_checkout_options_init`, `git_checkout_head`, `git_checkout_index`, `git_checkout_tree`

**Revparse** — `git_revparse_single`, `git_revparse_ext`

**Reset** — `git_reset`, `git_reset_default`

**Merge** — `git_annotated_commit_lookup`, `git_annotated_commit_from_ref`, `git_annotated_commit_id`, `git_annotated_commit_free`, `git_merge_base`, `git_merge_base_many`, `git_merge_analysis`, `git_merge_options_init`

**Graph** — `git_graph_ahead_behind`, `git_graph_descendant_of`

**Stash** — `git_stash_save`, `git_stash_apply`, `git_stash_drop`

**Reflog** — `git_reflog_read`, `git_reflog_entrycount`, `git_reflog_entry_byindex`, `git_reflog_entry_id_new`, `git_reflog_entry_message`, `git_reflog_free`

**Rebase** — `git_rebase_init`, `git_rebase_open`, `git_rebase_next`, `git_rebase_commit`, `git_rebase_abort`, `git_rebase_finish`, `git_rebase_free`, `git_rebase_operation_entrycount`, `git_rebase_operation_current`, `git_rebase_operation_byindex`, `git_rebase_options_init`, `git_rebase_orig_head_name`, `git_rebase_orig_head_id`, `git_rebase_onto_name`, `git_rebase_onto_id`

**Cherry-pick** — `git_cherrypick`, `git_cherrypick_commit`, `git_cherrypick_options_init`

**Revert** — `git_revert`, `git_revert_commit`, `git_revert_options_init`

**ODB** — `git_odb_new`, `git_odb_exists`, `git_odb_free`
