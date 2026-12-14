from io import StringIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import analyze_hunt
from autobot import deployment
from autobot.trace import TraceWriter
from calibration.policy_audit import events, scored
from calibration.series import independent


class Installation(unittest.TestCase):
    def setUp(self):
        temp=TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root=Path(temp.name)/"repo"
        self.game=Path(temp.name)/"game"
        self.dest=self.game/"reframework"/"autorun"
        self.dest.mkdir(parents=True)
        self.data=self.game/"reframework"/"data"/"OrangeAutoBot"
        (self.game/"dinput8.dll").write_bytes(b"")
        (self.root/"orange"/"policy").mkdir(parents=True)
        (self.root/"orange"/"quests.json").write_text('{"schema":1,"quests":[{"asset_id":"600100"}]}')
        self.module=Path("orange/policy/flow.lua")
        (self.root/self.module).write_text("return {}")
        (self.root/deployment.ENTRY).write_text('require("orange.policy.flow")')
        (self.dest/"other.lua").write_text("keep")

    def install(self):
        return deployment.install(self.root,self.game,self.data)

    def test_deep_copy_and_content_identity(self):
        first=self.install()
        self.assertEqual((self.dest/self.module).read_bytes(),(self.root/self.module).read_bytes())
        self.assertEqual(self.install()["updated"],0)
        (self.root/self.module).write_text("return {new=true}")
        second=self.install()
        self.assertNotEqual(first["build"],second["build"])
        self.assertEqual(json.loads((self.data/"build.json").read_bytes())["build"],second["build"])
        self.assertEqual((self.dest/"other.lua").read_text(),"keep")

    def test_missing_dependency_rejected_before_changes(self):
        (self.root/deployment.ENTRY).write_text('require("orange.policy.absent")')
        with self.assertRaises(ValueError):
            self.install()
        self.assertFalse(self.data.exists())
        self.assertFalse((self.dest/self.module).exists())

    def test_failed_publish_restores_previous_module(self):
        before=self.install()
        (self.root/self.module).write_text("return {new=1}")
        (self.root/deployment.ENTRY).write_text("error('new entry')")
        atomic=deployment.atomic
        def fail(path,content):
            if path.name==deployment.ENTRY.name:
                raise OSError("locked")
            atomic(path,content)
        with patch.object(deployment,"atomic",side_effect=fail),self.assertRaises(OSError):
            self.install()
        self.assertEqual((self.dest/self.module).read_text(),"return {}")
        self.assertEqual(json.loads((self.data/"build.json").read_bytes())["build"],before["build"])

    def test_real_tree(self):
        files=deployment.lua_sources(Path(__file__).resolve().parents[1])
        self.assertIn(self.module,files)
        self.assertEqual(files[-1],deployment.ENTRY)


class Recorder(unittest.TestCase):
    def test_snapshot_is_not_mutated_and_version_is_written_once(self):
        stream=StringIO()
        w=TraceWriter(stream,4,{"operation":"hunt","quest":"600100","config":{"lean":True}},
                      {"lua":"123","host":"456"})
        source={"phase":"hunt","obs":{"target_found":True,"decision_stage":"strike"},"supply":{"x":1}}
        w.observe(source,4.1,True)
        w.observe(source,4.2,True)
        a,b=map(json.loads,stream.getvalue().splitlines())
        self.assertIn("supply",source)
        self.assertNotIn("supply",a)
        self.assertEqual(a["runtime_version"]["lua"],"123")
        self.assertNotIn("runtime_version",b)
        self.assertEqual(analyze_hunt.decision_counts([a,b])["holds"]["strike"],2)


class Research(unittest.TestCase):
    def sample(self,t,move,**kwargs):
        o=dict(playing=True,quest_id=450,target_id=23,target_legendary=2,target_unique_index=1,
               target_object_address="m",target_found=True,distance=9,health=110,target_hp=5000,
               action_name=move,action_frame=144,rey_forecast={"family":"middle","source":"prior","first":"burst"},
               exchange={"reserve":"short_rail"})
        o.update(kwargs)
        return dict(phase="hunt",observed_at=t,foreground=True,obs=o)

    def test_one_per_action_and_no_cross_gap(self):
        a,b,c=(self.sample(t,"cRailgunMiddle") for t in (1,1.1,1.2))
        d=self.sample(1.3,"cRailgunMiddle",action_frame=7)
        self.assertEqual(list(events([a,b,c,d])),[("middle","reserve","middle")])
        for stop in (dict(b,foreground=False),dict(b,observed_at=2),self.sample(1.1,"cDash",target_object_address="other")):
            self.assertEqual(list(events([a,stop])),[])

    def test_matching_denominators(self):
        p={"first":{"next":"burst","sources":6,"count":12,"votes":7}}
        data=[({"k":"first"},"burst",.1),({"k":"missing"},"burst",.2)]
        totals=scored(p,data)
        self.assertEqual((totals["n"],totals["top"],totals["high"]),(1,1,0))
        with self.assertRaises(ValueError):
            independent([Path("a/a-abcdef.jsonl"),Path("b/b-abcdef.jsonl")])
