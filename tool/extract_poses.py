"""BlazePose landmarks for tool/evaluate_examples.dart: extract_poses.py <workDir> <repoRoot>."""
import sys,json,glob,os
import mediapipe as mp
from mediapipe.tasks import python as P
from mediapipe.tasks.python import vision as V
S=sys.argv[1]; R=sys.argv[2]
N={0:'nose',2:'left_eye',5:'right_eye',7:'left_ear',8:'right_ear',11:'left_shoulder',12:'right_shoulder',13:'left_elbow',14:'right_elbow',15:'left_wrist',16:'right_wrist',23:'left_hip',24:'right_hip',25:'left_knee',26:'right_knee',27:'left_ankle',28:'right_ankle',29:'left_heel',30:'right_heel',31:'left_foot_index',32:'right_foot_index'}
for m in ('lite','full','heavy'):
  for d in sorted(glob.glob(S+'/frames/*')):
    o=V.PoseLandmarkerOptions(base_options=P.BaseOptions(model_asset_path=f'{R}/KineticAI/public/models/pose_landmarker_{m}.task'),running_mode=V.RunningMode.VIDEO)
    out=[]
    with V.PoseLandmarker.create_from_options(o) as L:
      for i,f in enumerate(sorted(glob.glob(d+'/*.jpg'))):
        r=L.detect_for_video(mp.Image.create_from_file(f),int(i*1000/30))
        out.append({} if not r.pose_landmarks else {n:[round(r.pose_landmarks[0][k].x,5),round(r.pose_landmarks[0][k].y,5),round(r.pose_landmarks[0][k].visibility,3)] for k,n in N.items()})
    json.dump(out,open(f'{S}/pose/{os.path.basename(d)}.{m}.json','w'))
    print(m,os.path.basename(d),len(out),sum(1 for x in out if x))
