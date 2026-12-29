import unittest
from pathlib import Path
from prove_reduced_codec_gate import ALLOWED,EXPECTED_HASHES,TARGET,verify_graph,verify_commands
class CodecProofTests(unittest.TestCase):
    def graph(self):
        closure=set(ALLOWED)|{TARGET}
        summaries={TARGET:{'sources':[],'deps':sorted(ALLOWED)}}
        for label,sources in ALLOWED.items():
            summaries[label]={'sources':sorted(sources),'deps':[],'defines':[]}
        return closure,summaries,{k:{'defines':[]} for k in closure}
    def commands(self,src):
        result=[]
        for sources in ALLOWED.values():
            for name in sources:
                if name.endswith('.cc'):
                    result.append({'directory':str(src),'file':name[2:],'command':'clang -DSAFE=1 '+name[2:]})
        return result
    def test_exact_hash_inventory(self):
        source_paths={p[2:] for sources in ALLOWED.values() for p in sources}
        self.assertEqual(set(EXPECTED_HASHES)-source_paths,{'api/video_codecs/BUILD.gn','modules/video_coding/BUILD.gn'})
        self.assertEqual(len(EXPECTED_HASHES),13)
        for value in EXPECTED_HASHES.values():
            self.assertRegex(value['sha256'],r'^[0-9a-f]{64}$')
            self.assertRegex(value['gitBlobSha1'],r'^[0-9a-f]{40}$')
    def test_only_reviewed_exact_labels_can_pass(self):
        closure,summaries,defines=self.graph()
        blocked,proof=verify_graph(closure,summaries,defines)
        self.assertEqual(blocked,[])
        self.assertEqual(set(proof),set(ALLOWED))
    def test_new_metadata_source_and_forbidden_library_block(self):
        closure,summaries,defines=self.graph()
        summaries[TARGET]['sources']=['//api/video_codecs/h264_profile_level_id.cc']
        summaries[TARGET]['libs']=['ffmpeg.lib']
        blocked,_=verify_graph(closure,summaries,defines)
        self.assertTrue(any('unreviewed codec sources' in x for x in blocked))
        self.assertTrue(any('codec-related libs' in x for x in blocked))
    def test_unknown_codec_target_and_macro_zero_block(self):
        closure,summaries,defines=self.graph()
        unknown='//third_party/openh264:encoder';closure.add(unknown)
        summaries[unknown]={'sources':[],'deps':[]};summaries[TARGET]['deps'].append(unknown)
        defines[unknown]={'defines':['WEBRTC_USE_H264=0']}
        blocked,_=verify_graph(closure,summaries,defines)
        self.assertTrue(any('unreviewed codec target' in x for x in blocked))
        self.assertTrue(any('effective define' in x for x in blocked))
    def test_changed_source_owner_and_missing_target_block(self):
        closure,summaries,defines=self.graph()
        label=next(iter(ALLOWED));summaries[label]['sources']=[]
        summaries[TARGET]['sources']=list(ALLOWED[label]);defines.pop(label)
        blocked,_=verify_graph(closure,summaries,defines)
        self.assertTrue(any('exact reviewed source set differs' in x for x in blocked))
        self.assertTrue(any('missing effective defines' in x for x in blocked))
        self.assertTrue(any('unreviewed codec sources' in x for x in blocked))
    def test_actual_commands_all_reviewed_present(self):
        src=Path.cwd();closure,summaries,_=self.graph()
        blocked,evidence=verify_commands(src,closure,summaries,self.commands(src))
        self.assertEqual(blocked,[])
        self.assertGreater(len(evidence['reviewedSourceCommandSha256']),0)
    def test_actual_command_macro_even_defined_zero_and_response_block(self):
        src=Path.cwd();closure,summaries,_=self.graph();commands=self.commands(src)
        commands[0]['command']='clang-cl /DWEBRTC_USE_H264=0 file.cc'
        commands[1]['command']='clang @unknown.rsp file.cc'
        blocked,_=verify_commands(src,closure,summaries,commands)
        self.assertTrue(any('forbidden codec macro' in x for x in blocked))
        self.assertTrue(any('unexpanded compiler response' in x for x in blocked))
    def test_missing_compile_source_evidence_blocks(self):
        src=Path.cwd();closure,summaries,_=self.graph();commands=self.commands(src)[1:]
        blocked,_=verify_commands(src,closure,summaries,commands)
        self.assertTrue(any('missing actual compile command' in x for x in blocked))
if __name__=='__main__':unittest.main()
