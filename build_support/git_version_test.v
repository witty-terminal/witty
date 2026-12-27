module build_support

fn test_source_version_tag_and_branch_rules() {
	assert read_version_file(@VMODROOT)! == '0.0.10'
	assert read_vmod_version(@VMODROOT)! == '0.0.10'
	assert check_version_sync(@VMODROOT)! == '0.0.10'
	assert version_from_git('0.0.10', GitVersion{ branch: 'main', short_hash: '1234567' })! == '0.0.10-main+1234567'
	assert version_from_git('0.0.10', GitVersion{
		branch:     'main'
		short_hash: '1234567'
		changes:    true
	})! == '0.0.10-main+1234567'
	assert version_from_git('0.0.10', GitVersion{ branch: 'main', short_hash: '1234567', tag: 'tip' })! == '0.0.10-main+1234567'
	assert version_from_git('0.0.10', GitVersion{ tag: '0.0.10' })! == '0.0.10'
	assert version_from_git('0.0.10', GitVersion{ tag: 'v0.0.10' })! == '0.0.10'
	version_from_git('0.0.10', GitVersion{ tag: 'v1.2.3' }) or {
		assert err.msg().contains('tagged releases')
		return
	}
	assert false
}
