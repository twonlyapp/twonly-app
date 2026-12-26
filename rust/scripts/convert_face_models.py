"""Converts MediaPipe's float16 face models from TFLite to ONNX (NCHW inside, NHWC input)."""
import sys, numpy as np, onnx, tflite
from onnx import helper as h, numpy_helper as nh, TensorProto as TP
OP={v:k for k,v in vars(tflite.BuiltinOperator).items() if isinstance(v,int)}
def convert(src,dst,out_names):
    m=tflite.Model.GetRootAsModel(open(src,"rb").read(),0); g=m.Subgraphs(0)
    nodes=[]; inits=[]; const={}
    def data(i):
        t=g.Tensors(i); b=m.Buffers(t.Buffer())
        if b.DataLength()==0: return None
        dt={0:np.float32,1:np.float16,2:np.int32}[t.Type()]
        return np.frombuffer(b.DataAsNumpy().tobytes(),dt).reshape(t.ShapeAsNumpy() if t.ShapeLength() else ())
    def shape(i): return [int(x) for x in g.Tensors(i).ShapeAsNumpy()]
    def init(name,a): inits.append(nh.from_array(np.ascontiguousarray(a),name)); return name
    def c(i): return const[i] if i in const else data(i)
    t=lambda i:f"t{i}"
    inp=int(g.InputsAsNumpy()[0])
    nodes.append(h.make_node("Transpose",["input"],[t(inp)],perm=[0,3,1,2]))
    def act(o,kind,out):
        if kind==0: return out
        assert kind==1,kind   # RELU
        nodes.append(h.make_node("Relu",[out+"_pre"],[out])); return out+"_pre"
    def pads(same,ish,k,s):
        if not same: return [0]*4
        r=[]
        for d in (0,1):
            n=ish[d+1]; o=-(-n//s[d]); p=max((o-1)*s[d]+k[d]-n,0); r.append((p//2,p-p//2))
        return [r[0][0],r[1][0],r[0][1],r[1][1]]
    def opt(o,cls):
        x=cls(); b=o.BuiltinOptions(); x.Init(b.Bytes,b.Pos); return x
    for i in range(g.OperatorsLength()):
        o=g.Operators(i); oc=m.OperatorCodes(o.OpcodeIndex()); op=OP[max(oc.BuiltinCode(),oc.DeprecatedBuiltinCode())]
        I=[int(x) for x in o.InputsAsNumpy()]; O=int(o.Outputs(0)); n=t(O)
        if op=="DEQUANTIZE": const[O]=data(I[0]).astype(np.float32)
        elif op in("CONV_2D","DEPTHWISE_CONV_2D"):
            dw=op!="CONV_2D"; p=opt(o,tflite.DepthwiseConv2DOptions if dw else tflite.Conv2DOptions)
            assert p.DilationHFactor()==p.DilationWFactor()==1
            w=c(I[1]); s=(p.StrideH(),p.StrideW()); k=w.shape[1:3]
            w=w.transpose(3,0,1,2) if dw else w.transpose(0,3,1,2)
            nodes.append(h.make_node("Conv",[t(I[0]),init(n+"_w",w),init(n+"_b",c(I[2]))],[act(o,p.FusedActivationFunction(),n)],strides=s,kernel_shape=k,pads=pads(p.Padding()==0,shape(I[0]),k,s),group=w.shape[0] if dw else 1))
        elif op=="MAX_POOL_2D":
            p=opt(o,tflite.Pool2DOptions); k=(p.FilterHeight(),p.FilterWidth()); s=(p.StrideH(),p.StrideW()); assert p.FusedActivationFunction()==0
            nodes.append(h.make_node("MaxPool",[t(I[0])],[n],strides=s,kernel_shape=k,pads=pads(p.Padding()==0,shape(I[0]),k,s)))
        elif op=="ADD":
            p=opt(o,tflite.AddOptions); nodes.append(h.make_node("Add",[t(I[0]),t(I[1])],[act(o,p.FusedActivationFunction(),n)]))
        elif op=="RELU": nodes.append(h.make_node("Relu",[t(I[0])],[n]))
        elif op=="PRELU":
            a=c(I[1]).reshape(-1); nodes.append(h.make_node("PRelu",[t(I[0]),init(n+"_a",a.reshape(-1,1,1))],[n]))
        elif op=="PAD":
            q=c(I[1])[[0,3,1,2]]; nodes.append(h.make_node("Pad",[t(I[0]),init(n+"_p",q.T.reshape(-1).astype(np.int64))],[n]))
        elif op=="LOGISTIC": nodes.append(h.make_node("Sigmoid",[t(I[0])],[n]))
        elif op=="RESHAPE":
            x=t(I[0])
            if len(shape(I[0]))==4: nodes.append(h.make_node("Transpose",[x],[n+"_h"],perm=[0,2,3,1])); x=n+"_h"
            nodes.append(h.make_node("Reshape",[x,init(n+"_s",np.array(shape(O),np.int64))],[n]))
        elif op=="CONCATENATION":
            assert all(len(shape(j))==3 for j in I); nodes.append(h.make_node("Concat",[t(j) for j in I],[n],axis=opt(o,tflite.ConcatenationOptions).Axis()))
        else: raise SystemExit(op)
    outs=[]
    for tid,name in out_names.items():
        sh=shape(tid); nodes.append(h.make_node("Reshape",[t(tid),init(name+"_s",np.array([1,int(np.prod(sh[1:]))],np.int64))],[name])) if len(sh)!=3 else nodes.append(h.make_node("Identity",[t(tid)],[name]))
        outs.append(h.make_tensor_value_info(name,TP.FLOAT,[1,int(np.prod(sh[1:]))] if len(sh)!=3 else sh))
    G=h.make_graph(nodes,"face",[h.make_tensor_value_info("input",TP.FLOAT,shape(inp))],outs,inits)
    M=h.make_model(G,opset_imports=[h.make_opsetid("",13)],ir_version=8); onnx.checker.check_model(M); onnx.save(M,dst)
if __name__ == "__main__":
    directory = sys.argv[1]
    convert(f"{directory}/face_detector.tflite", f"{directory}/face_detector.onnx", {175: "boxes", 174: "scores"})
    convert(f"{directory}/face_landmark.tflite", f"{directory}/face_mesh.onnx", {213: "landmarks", 210: "presence"})
