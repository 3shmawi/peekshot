"""Makes assets/models/*.tflite from Google's published BodyPix (Apache 2.0).

Keeps only the person mask and the part maps, with 8-bit weights.

  pip install tensorflow
  python convert_models.py <folder with model.json and *.bin> <out.tflite> 353

Sources, below https://storage.googleapis.com/tfjs-models/savedmodel/bodypix/ :
  small: mobilenet/float/100/model-stride16.json
  large: resnet50/quant2/model-stride16.json   (save as model.json)
Pixel scales the models expect: small -1..1, large RGB minus the mean colour.
"""
import json, os, sys
os.environ['TF_CPP_MIN_LOG_LEVEL']='3'
import numpy as np, tensorflow as tf
from google.protobuf import json_format
src,out,size=sys.argv[1],sys.argv[2],int(sys.argv[3])
j=json.load(open(src+'/model.json'))
buf=b''.join(open(f'{src}/{p}','rb').read() for g in j['weightsManifest'] for p in g['paths'])
w={};o=0
for g in j['weightsManifest']:
    for s in g['weights']:
        q=s.get('quantization'); dt=np.dtype(q['dtype'] if q else s['dtype']); n=int(np.prod(s['shape'],dtype=int))
        a=np.frombuffer(buf,dt,n,o).reshape(s['shape']); o+=n*dt.itemsize
        if q: a=(a.astype('float32')*q['scale']+q['min']).astype(s['dtype'])
        w[s['name']]=a
assert o==len(buf),(o,len(buf))
gd=json_format.ParseDict({'node':[{**n,'attr':{k:v for k,v in n.get('attr',{}).items() if not(n['op']=='Const' and k=='value')}} for n in j['modelTopology']['node']]},tf.compat.v1.GraphDef(),ignore_unknown_fields=True)
for n in gd.node:
    if n.op=='Const': n.attr['value'].tensor.CopyFrom(tf.make_tensor_proto(w[n.name]))
# The files say [2,2,1,1], in the wrong order; the browser version then widens
# one direction only. Both directions scored the same or better on our crops.
DIL=[1,2,2,1]
for n in gd.node:
    if 'dilations' in n.attr and list(n.attr['dilations'].list.i)==[2,2,1,1]: n.attr['dilations'].list.i[:]=DIL
inp=[n.name for n in gd.node if n.op=='Placeholder'][0]
fn=tf.compat.v1.wrap_function(lambda: tf.import_graph_def(gd,name=''),[]).prune(inp+':0',['float_segments:0','float_part_heatmaps:0'])
@tf.function(input_signature=[tf.TensorSpec([1,size,size,3],tf.float32)])
def f(x):
    s,p=fn(x); return {'segments':tf.sigmoid(s),'parts':tf.sigmoid(p)}
c=tf.lite.TFLiteConverter.from_concrete_functions([f.get_concrete_function()])
c.optimizations=[tf.lite.Optimize.DEFAULT]
b=c.convert(); open(out,'wb').write(b)
it=tf.lite.Interpreter(model_content=b);it.allocate_tensors();i=it.get_input_details()[0]
x=np.random.default_rng(0).uniform(-1,1,(1,size,size,3)).astype('float32')
it.set_tensor(i['index'],x);it.invoke();ref=f(tf.constant(x))
d={}
for t in it.get_output_details():
    v=it.get_tensor(t['index']);k='parts' if v.shape[-1]==24 else 'segments';d[k]=float(np.abs(v-ref[k].numpy()).max())
print(os.path.basename(out),round(len(b)/1e6,1),'MB, input',size,'max diff vs original',d)
