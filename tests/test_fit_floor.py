import unittest
from calibration.fit_floor import fit,bounds,cell


def row(t,x,y=0,z=1,h="cDash"):
    return dict(t=t,x=x,y=y,z=z,h=h,u=23,hp=120,ride=False,dmg=False)


class GroundTrackTests(unittest.TestCase):
    def test_connect_only_walked_cells(self):
        seq=[row(j/10,x) for j,x in enumerate((1,2,3.7,4.1,5,6,5,4.2,3.6,3.0,2.7))]
        g=fit([seq])
        self.assertTrue(g[bounds(cell(2,1))][4]&1)
        self.assertTrue(g[bounds(cell(6,1))][4]&16)
        self.assertFalse(fit([seq[:3],seq[3:8]]))

    def test_cliff_or_jump_not_an_exit(self):
        cliff=[row(j/10,x,0 if x<4 else 8) for j,x in enumerate((1,2,3.7,4.1,5,6))]
        self.assertFalse(fit([cliff]))
        cliff[3]=row(.3,4.1,h="cStepUpWallDash")
        self.assertFalse(fit([cliff]))

    def test_mounted_and_stagger_excluded(self):
        line=[row(j/10,x) for j,x in enumerate((1,2,3.7,4.1,5,6))]
        for key in ("ride","dmg"):
            self.assertFalse(fit([[dict(r,**{key:True}) for r in line]]))
