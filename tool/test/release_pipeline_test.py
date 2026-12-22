"""Offline shared pipeline contracts; no compiler, signer, uploader or secrets."""
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import sys
import tarfile
import tempfile
import unittest
from unittest import mock

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import release_pipeline as pipeline
import check_workflow_lints as lints
import record_build_environment as inventory


def context(platform='windows', arch='amd64', **updates):
    targets={'android':['apk'],'windows':['exe'],'macos':['dmg'],'linux':['deb','appimage']+(['rpm'] if arch=='amd64' else [])}
    result={'schema_version':1,'flavor':'brand_a','platform':platform,'arch':'' if platform=='android' else arch,
            'product_version':'0.0.1','base_version':'0.8.93','build_number':30,'source_revision':'a'*40,
            'build_tag':'202610182200','package_prefix':'omo','package_app_name':'OmoFly','targets':targets[platform]}
    result.update(updates)
    return result


class MacRunnerConfigTests(unittest.TestCase):
    macos = Path(__file__).resolve().parents[2] / 'macos'

    def test_direct_build_selects_one_host_slice_with_native_fallback(self):
        config = (self.macos / 'Runner/Configs/Release.xcconfig').read_text(encoding='utf-8')
        settings = re.findall(r'(?m)^[ \t]*(\w+)[ \t]*=[ \t]*(.*)$', config)
        self.assertCountEqual(
            [(key, value) for key, value in settings if key == 'ARCHS' or key.startswith('FLCLASH_HOST_ARCH_')],
            [('FLCLASH_HOST_ARCH_arm64e', 'arm64'),
             ('FLCLASH_HOST_ARCH_arm64', 'arm64'),
             ('FLCLASH_HOST_ARCH_x86_64', 'x86_64'),
             ('ARCHS', '$(FLCLASH_HOST_ARCH_$(NATIVE_ARCH_ACTUAL):default=$(NATIVE_ARCH))')])
        self.assertEqual(dict(settings)['GCC_GENERATE_DEBUGGING_SYMBOLS'], 'YES')

    def test_release_and_profile_share_symbols_but_not_jit_permission(self):
        project = (self.macos / 'Runner.xcodeproj/project.pbxproj').read_text(encoding='utf-8')

        def configuration(owner, mode, filename):
            # Follow the configuration list, not similarly named RunnerTests or Flutter Assemble blocks.
            marker = f'Build configuration list for {owner} "Runner" */ = {{'
            entries = project.split(marker, 1)[1].split(');', 1)[0]
            identifier, = re.findall(rf'(\w+) /\* {mode} \*/', entries)
            block = project.split(f'{identifier} /* {mode} */ = {{', 1)[1].split('\n\t\t};', 1)[0]
            self.assertIn(f'name = {mode};', block)
            reference, = re.findall(r'baseConfigurationReference = (\w+)', block)
            self.assertRegex(project, rf'{reference} /\* .*? \*/ = \{{isa = PBXFileReference; .*?path = {re.escape(filename)};')
            return block

        app_info = (self.macos / 'Runner/Configs/AppInfo.xcconfig').read_text(encoding='utf-8')
        for mode, plist in [('Release', 'Release'), ('Profile', 'DebugProfile')]:
            with self.subTest(mode=mode):
                base = configuration('PBXProject', mode, 'Release.xcconfig')
                target = configuration('PBXNativeTarget', mode, 'AppInfo.xcconfig')
                self.assertIn('DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";', base)
                self.assertIn('COPY_PHASE_STRIP = NO;', base)
                self.assertNotRegex(base, r'\b(ARCHS|GCC_GENERATE_DEBUGGING_SYMBOLS)\s*=')
                self.assertNotRegex(target + app_info,
                                    r'\b(ARCHS|GCC_GENERATE_DEBUGGING_SYMBOLS|DEBUG_INFORMATION_FORMAT|COPY_PHASE_STRIP)\s*=')
                path = f'Runner/{plist}.entitlements'
                self.assertIn(f'CODE_SIGN_ENTITLEMENTS = {path};', target)
                permissions = plistlib.loads((self.macos / path).read_bytes())
                self.assertEqual(permissions.get('com.apple.security.cs.allow-jit', False), mode == 'Profile')
                self.assertTrue(permissions['com.apple.security.files.user-selected.read-write'])
                self.assertTrue(permissions['com.apple.security.personal-information.location'])


class PipelineTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name);self.dist=self.root/'dist';self.dist.mkdir()
        self.report=self.root/'report.json'

    @unittest.skipIf(os.name == 'nt', 'Directory symlink fixture requires POSIX')
    def test_cache_root_alias_is_allowed_but_redirected_records_are_not(self):
        project = self.root / 'project'
        slot = project / '.dart_tool/hooks_runner/setup/slot'
        slot.mkdir(parents=True)
        alias = self.root / 'alias'
        alias.symlink_to(project, target_is_directory=True)
        record = slot / 'dependencies.dependencies_hash_file.json'
        data = {'file_system': [{'size': 1, 'last_modified': 2, 'hash': 'abc'}]}
        record.write_text(json.dumps(data))
        pipeline.require_native_content_checks(alias)
        self.assertEqual(json.loads(record.read_text()), {'file_system': [{'hash': 'abc'}]})
        outside = self.root / 'outside'
        outside.mkdir()
        target = outside / record.name
        target.write_text(json.dumps(data))
        record.unlink()
        record.symlink_to(target)
        with self.assertRaisesRegex(pipeline.PipelineError, 'unexpected_native_cache_path'):
            pipeline.require_native_content_checks(alias)
        record.unlink()
        slot.rmdir()
        slot.symlink_to(outside, target_is_directory=True)
        with self.assertRaisesRegex(pipeline.PipelineError, 'unexpected_native_cache_path'):
            pipeline.require_native_content_checks(alias)
        self.assertEqual(json.loads(target.read_text()), data)

    def test_mac_architecture_reaches_real_package_subprocess_for_both_brands(self):
        for flavor in ('brand_a','brand_b'):
            for arch, expected, excluded in [('amd64','x86_64','arm64'),('arm64','arm64','x86_64')]:
                c=context('macos',arch,flavor=flavor)
                path=self.root/'context.json';path.write_text(json.dumps(c))
                inherited={'FLUTTER_XCODE_ARCHS':'arm64 x86_64','FLUTTER_XCODE_EXCLUDED_ARCHS':expected,
                           'FLUTTER_MACOS_ARM64_ONLY':'true','KEEP':'sentinel'}
                with mock.patch.dict(os.environ,inherited),mock.patch('verify_brand_identity.verify'), mock.patch.object(pipeline,'record_final_macos_inventory'), \
                     mock.patch.object(pipeline.shutil,'which',return_value='dart-fixture'), \
                     mock.patch.object(pipeline.subprocess,'run',return_value=mock.Mock(returncode=0)) as run:
                    self.assertEqual(pipeline.main(['package','--context',str(path),'--dist',str(self.dist)]),0)
                    env=run.call_args.kwargs['env']
                    self.assertEqual(env['FLUTTER_XCODE_ARCHS'],expected)
                    self.assertEqual(env['FLUTTER_XCODE_EXCLUDED_ARCHS'],excluded)
                    self.assertEqual(env['FLUTTER_XCODE_ONLY_ACTIVE_ARCH'],'NO')
                    self.assertEqual(env['FLUTTER_MACOS_ARM64_ONLY'],'false')
                    self.assertEqual(env['KEEP'],'sentinel')
                    self.assertEqual(os.environ['FLUTTER_XCODE_ARCHS'],'arm64 x86_64')
        for platform,arch in [('android',''),('linux','amd64'),('windows','amd64')]:
            self.assertEqual(pipeline.package_environment(context(platform,arch),{'KEEP':'value'}),{'KEEP':'value'})

    def test_context_rejects_unknown_secret_fields_and_invalid_identity(self):
        path=self.root/'context.json'
        for changes in ({'secret':'sensitive'}, {'build_number':0},{'build_number':True},{'platform':'windows','arch':'x86'},
                        {'package_prefix':'../../x'}, {'product_version':'0.0.1\ninjection'}, {'targets':['exe','exe']}):
            path.write_text(json.dumps(context(**changes)))
            with self.subTest(changes=changes),self.assertRaises(pipeline.PipelineError):pipeline.read_context(path)

    def test_argv_all_platforms_and_local_optional_formats(self):
        for target,arch in [('windows','amd64'),('windows','arm64'),('android',''),('linux','amd64'),('linux','arm64'),('macos','amd64'),('macos','arm64')]:
            c=context(target,arch);args=pipeline.package_arguments(c)
            self.assertIn('build-number=30',next(a for a in args if a.startswith('--flutter-build-args=')))
            self.assertIn('split-debug-info=build/debug-info', ' '.join(args))
            if target=='android':
                self.assertIn('--build-target-platform=android-arm,android-arm64',args)
                self.assertNotIn('target-platform=',next(a for a in args if a.startswith('--flutter-build-args=')))
                self.assertNotIn('--description',args)
            else:self.assertEqual(args[args.index('--description')+1],arch)
        self.assertIn('exe,zip',pipeline.package_arguments(context(targets=['exe','zip'])))
        self.assertIn('deb,appimage',pipeline.package_arguments(context('linux',targets=['deb','appimage'])))

    def test_compose_preserves_private_defines_without_putting_them_in_context(self):
        defines=self.root/'defines.json';out=self.root/'env.json'
        defines.write_text(json.dumps({'XB_FLAVOR_ID':'brand_a','PRIVATE_MARKER':'not-for-report'}))
        pipeline.compose(context(),defines,self.root/'missing-core.json',out)
        data=json.loads(out.read_text());self.assertEqual(data['PRIVATE_MARKER'],'not-for-report')
        self.assertEqual(data['XB_BUILD_NUMBER'],'30');self.assertEqual(data['XB_PRODUCT_VERSION'],'0.0.1')
        if os.name!='nt':self.assertEqual(out.stat().st_mode & 0o777,0o600)
        pipeline.compose(context(),defines,self.root/'missing-core.json',out,app_env='beta')
        self.assertEqual(json.loads(out.read_text())['APP_ENV'],'beta')
        defines.write_text('{"XB_FLAVOR_ID":"brand_b"}')
        with self.assertRaises(pipeline.PipelineError):pipeline.compose(context(),defines,self.root/'none',out)

    def test_all_platform_inventories_are_exact_and_idempotent(self):
        for target,arch in [('windows','amd64'),('windows','arm64'),('android',''),('linux','amd64'),('linux','arm64'),('macos','amd64'),('macos','arm64')]:
            c=context(target,arch)
            for p in self.dist.iterdir():p.unlink()
            names = (['OmoFly-0.8.93-android-armeabi-v7a-brand_a.apk',
                      'OmoFly-0.8.93-android-arm64-v8a-brand_a.apk'] if target == 'android'
                     else ['raw-'+suffix for suffix,_ in pipeline.expected_artifacts(c)])
            for name in names:(self.dist/name).write_bytes(b'fixture')
            report=pipeline.normalize(c,self.dist,self.report)
            self.assertTrue(report['passed']);self.assertEqual(len(report['artifacts']),len(c['targets']) if target!='android' else 2)
            self.assertEqual({p.name for p in self.dist.iterdir()},{x['file'] for x in report['artifacts']})
            self.assertEqual(pipeline.normalize(c,self.dist,self.report),report)
            self.assertTrue(all(x['sha256']==hashlib.sha256(b'fixture').hexdigest() for x in report['artifacts']))
            self.assertNotIn('PRIVATE_MARKER',self.report.read_text())

    def test_missing_duplicate_empty_extra_and_existing_destination_never_overwrite(self):
        for names in [[],['one-setup.exe','two-setup.exe'],['one-setup.exe','extra.zip'],['one-setup.exe','omo-0.0.1-windows-amd64-setup.exe']]:
            for p in self.dist.iterdir():p.unlink()
            for name in names:(self.dist/name).write_bytes(b'keep')
            before={p.name:p.read_bytes() for p in self.dist.iterdir()}
            with self.subTest(names=names),self.assertRaises(pipeline.PipelineError):pipeline.normalize(context(),self.dist,self.report)
            self.assertEqual({p.name:p.read_bytes() for p in self.dist.iterdir()},before)
            self.assertFalse(json.loads(self.report.read_text())['passed'])
        for p in self.dist.iterdir():p.unlink()
        (self.dist/'empty-setup.exe').touch()
        with self.assertRaises(pipeline.PipelineError):pipeline.normalize(context(),self.dist,self.report)

    def test_android_raw_name_requires_current_brand_version_name_and_exact_abi(self):
        c=context('android','')
        arm32='OmoFly-0.8.93-android-armeabi-v7a-brand_a.apk'
        arm64='OmoFly-0.8.93-android-arm64-v8a-brand_a.apk'
        for invalid in [arm32.replace('brand_a','brand_b'), arm32.replace('0.8.93','0.8.92'),
                        arm32.replace('OmoFly','omo'), arm32.replace('armeabi-v7a','x86_64'),
                        'raw-armeabi-v7a.apk', 'prefix-'+arm32]:
            for p in self.dist.iterdir():p.unlink()
            for name in (invalid,arm64):(self.dist/name).write_bytes(b'keep')
            before={p.name:p.read_bytes() for p in self.dist.iterdir()}
            with self.subTest(invalid=invalid),mock.patch.object(Path,'rename') as rename:
                with self.assertRaises(pipeline.PipelineError):pipeline.normalize(c,self.dist,self.report)
                rename.assert_not_called()
            self.assertEqual({p.name:p.read_bytes() for p in self.dist.iterdir()},before)

    @unittest.skipIf(os.name=='nt','Symlink fixture requires POSIX')
    def test_package_symlink_is_not_followed_or_renamed(self):
        real=self.root/'source';real.write_bytes(b'keep')
        (self.dist/'one-setup.exe').symlink_to(real)
        with self.assertRaises(pipeline.PipelineError):pipeline.normalize(context(),self.dist,self.report)
        self.assertEqual(real.read_bytes(),b'keep')

    def test_postbuild_verification_detects_changed_bytes_or_mixed_batch(self):
        (self.dist/'old-setup.exe').write_bytes(b'fixture')
        report=pipeline.normalize(context(),self.dist,self.report)
        files=pipeline.verified_files(context(),self.dist,self.report)
        self.assertEqual(len(files),1)
        # Non-package support files are never included in the upload file list.
        (self.dist/'diagnostic.txt').write_text('do not upload')
        self.assertEqual(pipeline.verified_files(context(),self.dist,self.report),files)
        with self.assertRaises(pipeline.PipelineError):pipeline.verified_files(context(build_number=31),self.dist,self.report)
        Path(files[0]).write_bytes(b'changed')
        with self.assertRaises(pipeline.PipelineError):pipeline.verified_files(context(),self.dist,self.report)

    def test_existing_local_packages_stop_before_compilation_without_deletion(self):
        old=self.dist/'previous.apk';old.write_bytes(b'keep')
        path=self.root/'context.json';path.write_text(json.dumps(context()))
        with mock.patch.object(pipeline.subprocess,'run') as run,mock.patch('sys.stderr',new=io.StringIO()):
            self.assertEqual(pipeline.main(['package','--context',str(path),'--dist',str(self.dist)]),1)
            run.assert_not_called()
        self.assertEqual(old.read_bytes(),b'keep')

    def _upload_fixture(self):
        (self.dist/'old-setup.exe').write_bytes(b'fixture')
        pipeline.normalize(context(),self.dist,self.report)
        context_path=self.root/'context.json';context_path.write_text(json.dumps(context()))
        argv=['upload','--context',str(context_path),'--dist',str(self.dist),'--manifest',str(self.report)]
        tag='pkg-brand_a-b30-r456-a1'
        bot={'login':'github-actions[bot]'}
        draft=dict(id=123,tag_name=tag,target_commitish='a'*40,draft=True,assets=[],author=bot,
                   name='brand_a (build 30) · run 456',
                   body='构建草稿，仅协作者可见。flavor=brand_a build=30 source='+'a'*40+'。以对应 Actions 运行结果为准。')
        asset=dict(id=42,name='omo-0.0.1-windows-amd64-setup.exe',size=7,state='uploaded',
                   uploader=bot,digest='sha256:'+hashlib.sha256(b'fixture').hexdigest())
        env=mock.patch.dict(os.environ,{'TAG':tag,'GITHUB_REPOSITORY':'fixture/repo',
                                        'DRAFT_ID':'123','GITHUB_RUN_ID':'456'})
        env.start()
        self.addCleanup(env.stop)
        return argv,draft,asset

    def _upload_calls(self,argv,responses,code):
        replies=[mock.Mock(stdout=json.dumps(r)) if not isinstance(r,Exception) else r for r in responses]
        with mock.patch.object(pipeline.subprocess,'run',side_effect=replies) as run, \
                mock.patch('sys.stderr',new=io.StringIO()):
            self.assertEqual(pipeline.main(argv),code)
        commands=[c.args[0] for c in run.call_args_list]
        self.assertEqual(len(commands),len(responses))
        for command in commands:
            self.assertEqual(command[:2],['gh','api'])
            if '--method' in command:
                self.assertEqual(command[command.index('--method')+1],'POST')
                self.assertNotIn('--silent',command)
            else:
                self.assertEqual(command[2],'repos/fixture/repo/releases/123')
        return [c for c in commands if 'POST' in c]

    def test_upload_uses_only_verified_manifest_files_and_propagates_failure(self):
        argv,draft,asset=self._upload_fixture()
        tag=draft['tag_name']
        with mock.patch.dict(os.environ,{'TAG':tag,'GITHUB_REPOSITORY':'fixture/repo',
                                         'DRAFT_ID':'123','GITHUB_RUN_ID':'456'}):
            for bad in [{'GITHUB_RUN_ID':'123'},{'DRAFT_ID':''},{'TAG':'pkg-brand_a-b31-r456-a1'},
                        {'TAG':'pkg-brand_b-b30-r456-a1'},{'TAG':'pkg-brand_a-v0.0.1'}]:
                with self.subTest(bad=bad),mock.patch.dict(os.environ,bad), \
                        mock.patch.object(pipeline.subprocess,'run') as run,mock.patch('sys.stderr',new=io.StringIO()):
                    self.assertEqual(pipeline.main(argv),1)
                    run.assert_not_called()
            with mock.patch.object(pipeline.subprocess,'run',side_effect=[
                    mock.Mock(stdout=json.dumps(draft)),pipeline.subprocess.CalledProcessError(7,'gh')]) as run:
                self.assertEqual(pipeline.main(argv),7)
                command=run.call_args.args[0]
                self.assertIn(str(self.dist/'omo-0.0.1-windows-amd64-setup.exe'),command)
                self.assertNotIn('dist/*',command)
            for change in ({'id':456},{'id':True},{'draft':1},{'target_commitish':'b'*40},
                           {'author':{'login':'manual'}},{'name':'edited'},{'body':'edited'},
                           {'assets':[dict(asset,id=False)]}):
                with self.subTest(change=change),mock.patch('sys.stderr',new=io.StringIO()), \
                        mock.patch.object(pipeline.subprocess,'run',side_effect=[
                            mock.Mock(stdout=json.dumps({**draft,**change}))]):
                    self.assertEqual(pipeline.main(argv),1)
            (self.dist/'omo-0.0.1-windows-amd64-setup.exe').write_bytes(b'altered')
            with mock.patch.object(pipeline.subprocess,'run') as run,mock.patch('sys.stderr',new=io.StringIO()):
                self.assertEqual(pipeline.main(argv),1)
                run.assert_not_called()

    def test_upload_reuses_exact_match_and_refuses_every_conflict_without_writes(self):
        argv,draft,asset=self._upload_fixture()
        existing=dict(draft,assets=[asset])
        self.assertEqual(self._upload_calls(argv,[existing,existing],0),[])
        self.assertEqual(self._upload_calls(argv,[existing,dict(existing,draft=False)],1),[])
        for change in (dict(id=0),dict(state='starter'),dict(size=True),dict(size=8),
                       dict(digest=None),dict(digest='sha256:'+'1'*64),
                       dict(uploader={'login':'manual'})):
            with self.subTest(change=change):
                self.assertEqual(self._upload_calls(argv,[dict(draft,assets=[dict(asset,**change)])],1),[])
        for other in (dict(asset,id=43),dict(asset,name='omo-0.0.1-linux-amd64.deb'),
                      dict(asset,id=43,name='manual.apk')):
            self.assertEqual(self._upload_calls(argv,[dict(draft,assets=[asset,other])],1),[])

    def test_upload_checks_receipt_then_reloads_the_same_draft_and_asset(self):
        argv,draft,asset=self._upload_fixture()
        final=dict(draft,assets=[asset])
        posts=self._upload_calls(argv,[draft,asset,final],0)
        self.assertEqual(len(posts),1)
        self.assertEqual(posts[0][2],'https://uploads.github.com/repos/fixture/repo/releases/123/assets?name='+asset['name'])
        for change in (dict(name='other.apk'),dict(state='starter'),dict(size=8),dict(id=True),
                       dict(uploader={'login':'manual'}),dict(digest='sha256:'+'b'*64),dict(digest=None)):
            with self.subTest(change=change):
                self.assertEqual(len(self._upload_calls(argv,[draft,dict(asset,**change)],1)),1)
        for change in (dict(draft=False),dict(id=124),dict(body='changed'),dict(assets=[]),
                       dict(assets=[dict(asset,id=43)]),dict(assets=[dict(asset,size=8)]),
                       dict(assets=[dict(asset,digest='sha256:'+'c'*64)])):
            with self.subTest(change=change):
                self.assertEqual(len(self._upload_calls(argv,[draft,asset,dict(final,**change)],1)),1)
        failure=pipeline.subprocess.CalledProcessError(7,'gh')
        self.assertEqual(len(self._upload_calls(argv,[draft,asset,failure],7)),1)

    def test_upload_preflights_all_names_and_pins_previous_assets_across_parallel_uploads(self):
        argv,draft,asset=self._upload_fixture()
        (self.dist/asset['name']).unlink()
        c=context('android')
        (self.root/'context.json').write_text(json.dumps(c))
        for _,name in pipeline.expected_artifacts(c):
            (self.dist/name).write_bytes(b'fixture')
        report=pipeline.normalize(c,self.dist,self.report)
        first,second=[dict(asset,name=row['file'],id=i) for i,row in enumerate(report['artifacts'],50)]
        conflict=dict(second,digest='sha256:'+'d'*64)
        self.assertEqual(self._upload_calls(argv,[dict(draft,assets=[conflict])],1),[])
        after=dict(draft,assets=[first,asset])
        final=dict(draft,assets=[first,asset,second])
        parallel=dict(draft,assets=[dict(asset,state='starter',size=0,digest=None)])
        self.assertEqual(len(self._upload_calls(argv,[parallel,first,after,second,final],0)),2)
        for changed in (dict(draft,assets=[asset,second]),dict(draft,assets=[dict(first,id=98),asset,second]),
                        dict(draft,assets=[first,second]),dict(draft,assets=[first,dict(asset,id=98),second])):
            self.assertEqual(len(self._upload_calls(argv,[draft,first,after,second,changed],1)),2)
        self.assertEqual(len(self._upload_calls(argv,[draft,first,dict(draft,assets=[first,conflict])],1)),1)

    def test_validation_finishes_before_first_rename(self):
        (self.dist/'a.deb').write_bytes(b'keep')
        with mock.patch.object(Path,'rename') as rename,self.assertRaises(pipeline.PipelineError):
            pipeline.normalize(context('linux','arm64'),self.dist,self.report)
        rename.assert_not_called()

    def test_linter_archives_require_hash_and_regular_member(self):
        buf=io.BytesIO()
        with tarfile.open(fileobj=buf,mode='w:gz') as tar:
            member=tarfile.TarInfo('tool/actionlint');member.size=4;tar.addfile(member,io.BytesIO(b'test'))
        raw=buf.getvalue();digest=hashlib.sha256(raw).hexdigest()
        self.assertEqual(lints.verified_binary(raw,digest,'actionlint'),b'test')
        with self.assertRaises(ValueError):lints.verified_binary(raw,'0'*64,'actionlint')
        with self.assertRaises(ValueError):lints.verified_binary(raw,digest,'missing')

    def test_tool_inventory_excludes_raw_output_and_secrets(self):
        with mock.patch.object(inventory.subprocess,'run',return_value=mock.Mock(returncode=0,stdout='tool 1.2.3 PRIVATE_MARKER token=secret',stderr='')):
            self.assertEqual(inventory.command_version(['fixture']),{'status':'ok','versions':['1.2.3']})
        with mock.patch.object(inventory.subprocess,'run',return_value=mock.Mock(returncode=0,stdout='go version go1.24.0 linux/amd64',stderr='')):
            self.assertEqual(inventory.command_version(['fixture'])['versions'],['1.24.0'])
        with mock.patch.dict(os.environ,{'ImageOS':'ubuntu24','ImageVersion':'20261018.1','SENTRY_AUTH_TOKEN':'PRIVATE_MARKER'}), mock.patch.object(inventory,'command_version',return_value={'status':'ok','versions':['1.2.3']}), mock.patch.object(inventory.subprocess,'run',return_value=mock.Mock(returncode=0,stdout='{}')):
            report=inventory.collect('linux',self.root)
            self.assertEqual(report['runner_image']['ImageVersion'],'20261018.1')
            self.assertNotIn('PRIVATE_MARKER',json.dumps(report))
        with mock.patch.object(inventory.subprocess,'run',side_effect=FileNotFoundError):
            self.assertEqual(inventory.command_version(['fixture'])['status'],'unavailable')


if __name__=='__main__':unittest.main()
