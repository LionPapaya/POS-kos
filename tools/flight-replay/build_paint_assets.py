#!/usr/bin/env python3
"""Recover OBJ UVs from local KSP meshes and bake the supplied craft's TU paint.

Local authoring only: requires numpy, scipy, Pillow and taniwha/io_object_mu's
standalone mu.py (--mu-reader-dir). Generated game textures stay in this ignored
local viewer. The printable OBJ is kept intact. No game files are modified.
"""
from pathlib import Path
import argparse
import copy
import hashlib
import json
import re
import sys
import numpy as np
from PIL import Image
from scipy.spatial import cKDTree
from scipy.spatial.transform import Rotation

class Node:
    def __init__(self, name=''):
        self.name, self.values, self.children = name, [], []
    def get(self, key, default=''):
        return next((v for k,v in reversed(self.values) if k == key), default)
    def all(self, key):
        return [v for k,v in self.values if k == key]

def parse(text):
    root = Node(); stack = [root]; pending = ''
    for line in text.replace('\ufeff','').splitlines():
        line = line.split('//',1)[0].strip()
        if not line: continue
        for token in re.split(r'([{}])',line):
            token = token.strip()
            if not token: continue
            if token == '{':
                node = Node(pending); stack[-1].children.append(node); stack.append(node); pending = ''
            elif token == '}':
                if len(stack)>1: stack.pop()
            elif '=' in token:
                key,val = token.split('=',1); stack[-1].values.append((key.strip(),val.strip()))
            else: pending = token
    return root

def numbers(text, default):
    try: return [float(v) for v in text.split(',')]
    except ValueError: return default

def transform(position, rotation, scale):
    matrix = np.eye(4); matrix[:3,:3] = Rotation.from_quat(rotation).as_matrix() @ np.diag(scale); matrix[:3,3] = position
    return matrix

def mu_transform(t, is_root=False):
    return transform([0,0,0] if is_root else t.localPosition, [*t.localRotation[1:],t.localRotation[0]], t.localScale)

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--craft',required=True,type=Path)
    ap.add_argument('--game-data',type=Path,default=Path.home()/'Library/Application Support/Steam/steamapps/common/Kerbal Space Program/GameData')
    ap.add_argument('--mu-reader-dir',required=True,type=Path)
    args=ap.parse_args(); sys.path.insert(0,str(args.mu_reader_dir)); from mu import Mu
    out=Path(__file__).resolve().parent/'assets'; texout=out/'paint';texout.mkdir(exist_ok=True)
    parts=[p for p in parse(args.craft.read_text()).children if p.name=='PART']
    wanted={p.get('part').rsplit('_',1)[0].replace('.','_') for p in parts}
    part_cfgs={}; sets={}
    for path in args.game_data.rglob('*.cfg'):
        # Ignore generated caches and unrelated huge mod data.
        try: text=path.read_text(encoding='utf-8-sig')
        except (UnicodeError,OSError): continue
        if not ('PART' in text or 'KSP_TEXTURE_SET' in text): continue
        nodes=parse(text).children
        for node in nodes:
            if node.name=='PART' and node.get('name').replace('.','_') in wanted:
                part_cfgs[node.get('name').replace('.','_')]=(node,path)
            if node.name.startswith(('KSP_TEXTURE_SET', '+KSP_TEXTURE_SET')):
                name=node.get('@name') or node.get('name')
                if name: sets[name]=node
    final_cache=args.game_data/'ModuleManager.ConfigCache'
    if final_cache.exists():
        for entry in parse(final_cache.read_text(encoding='utf-8-sig')).children:
            for node in entry.children:
                if node.name=='PART' and node.get('name').replace('.','_') in wanted:
                    parent=entry.get('parentUrl').lstrip('/')
                    part_cfgs[node.get('name').replace('.','_')]=(node,args.game_data/parent)
                elif node.name=='KSP_TEXTURE_SET' and node.get('name'):
                    sets[node.get('name')]=node
    cache={}
    def resolve_set(name, seen=None):
        if name in cache: return copy.deepcopy(cache[name])
        if name not in sets or name in (seen or set()): return []
        node=sets[name]; base=re.match(r'\+KSP_TEXTURE_SET\[([^\]]+)\]',node.name)
        materials=resolve_set(base[1],(seen or set())|{name}) if base else []
        for patch in node.children:
            if 'MATERIAL' not in patch.name: continue
            if patch.name.startswith('@'):
                index=int(patch.name.split(',')[-1]) if ',' in patch.name else 0
                while len(materials)<=index: materials.append(Node('MATERIAL'))
                material=materials[index]
            else:
                material=Node('MATERIAL'); materials.append(material)
            for key,val in patch.values:
                if key.startswith('@texture'):
                    field=val.split(',')[0]; material.values=[(k,v) for k,v in material.values if not(k=='texture' and v.split(',')[0]==field)]
                    material.values.append(('texture',val))
                elif key.startswith('@'):
                    field=key[1:].split(',')[0]; material.values=[(k,v) for k,v in material.values if k!=field];material.values.append((field,val))
                else: material.values.append((key,val))
        cache[name]=copy.deepcopy(materials);return materials
    def image_path(stem, folder):
        if not stem: return None
        stem=re.sub(r'\.(mbm|png|dds|tga)$','',stem,flags=re.I)
        for base in [args.game_data/stem, folder/Path(stem).name]:
            for ext in ['.dds','.png','.tga']:
                path=Path(str(base)+ext)
                if path.exists(): return path
        return None
    materials=[{'name':'Unmatched source surface','color':[.8,.82,.8],'roughness':.6,'metalness':.12}]; material_cache={}
    def make_material(mu, material_index, mesh_name, cfg, folder, part):
        material=mu.materials[material_index]
        fields={key:mu.textures[val.index].name for key,val in material.textureProperties.items() if 0<=val.index<len(mu.textures)}
        palette=None; norms=[.74,.74,.74]; set_name='stock'
        for module in part.children:
            if module.get('name')!='KSPTextureSwitch':continue
            selected=module.get('currentTextureSet')
            for patch in resolve_set(selected):
                meshes=patch.all('mesh'); excluded=patch.all('excludeMesh')
                if (meshes and mesh_name not in meshes) or mesh_name in excluded:continue
                for text in patch.all('texture'):
                    key,val=text.split(',',1);fields[key]=val
                for text in patch.all('vector'):
                    if text.startswith('_DiffuseNorm,'):norms=numbers(text.split(',',1)[1],[.74]*3)
                if selected.startswith('MWNN_Stock_Paint'):
                    palette=[numbers(item,[1,1,1,.4,0,1]) for item in module.get('persistentData').split(';')]
                    if len(palette)!=3:palette=None
                set_name=selected
        key=json.dumps([fields,palette,norms],sort_keys=True)
        if key in material_cache:return material_cache[key]
        index=len(materials);material_cache[key]=index
        desc={'name':material.name+' / '+set_name,'roughness':.58,'metalness':.12}
        main=image_path(fields.get('_MainTex'),folder)
        if main:
            try:
                image=Image.open(main).convert('RGBA');image.thumbnail((1024,1024))
                raw=np.asarray(image).astype(float)/255
                rgb=raw[:,:,:3]
                mask_path=image_path(fields.get('_MaskTex'),folder) if palette else None
                if mask_path:
                    mask=np.asarray(Image.open(mask_path).convert('RGB').resize(image.size,Image.Resampling.BILINEAR)).astype(float)/255
                    weights=mask/np.maximum(1,mask.sum(2,keepdims=True));total=np.clip(mask.sum(2,keepdims=True),0,1)
                    colors=np.array([p[:3] for p in palette]);norm=np.maximum(.05,np.array(norms[:3]))
                    tint=np.einsum('hwc,cd->hwd',weights,colors/norm[:,None])
                    rgb=rgb*(1-total)+rgb*tint
                    # Smoothness and metallic are saved alongside each RGB swatch.
                    rough=np.clip(1-np.einsum('hwc,c->hw',weights,[p[3] for p in palette]),.18,.95)
                    metal=np.clip(np.einsum('hwc,c->hw',weights,[p[4] for p in palette]),0,1)
                    mr=np.zeros((*rough.shape,3));mr[:,:,1]=rough;mr[:,:,2]=metal
                    mrname=f'{index:02d}-surface.png';Image.fromarray(np.uint8(mr*255)).save(texout/mrname)
                    desc['surfaceMap']='assets/paint/'+mrname;desc['metalness']=.65;desc['roughness']=1
                # DDS rows and KSP UVs use opposite vertical conventions to PNG.
                rgba=np.dstack([np.clip(rgb,0,1),np.ones_like(raw[:,:,3])])
                filename=f'{index:02d}-albedo.png';Image.fromarray(np.uint8(rgba*255)).save(texout/filename)
                desc['map']='assets/paint/'+filename
            except Exception as error: print('Texture fallback',main,error)
        materials.append(desc);return index
    triangles=[];uvs=[];ids=[];missing=[];loaded={}
    for part in parts:
        name=part.get('part').rsplit('_',1)[0].replace('.','_')
        if name not in part_cfgs:missing.append(name);continue
        cfg,path=part_cfgs[name];models=[m for m in cfg.children if m.name=='MODEL']
        if not models:
            model=Node('MODEL');model.values=[('model',str((path.parent/cfg.get('mesh','model.mu')).relative_to(args.game_data)).removesuffix('.mu'))];models=[model]
        p=numbers(part.get('pos'),[0,10,0]);q=numbers(part.get('rot'),[0,0,0,1]);mirror=numbers(part.get('mir'),[1,1,1])
        scale=float(cfg.get('rescaleFactor','1'))
        partmat=transform([p[0],p[2],p[1]],[-q[0],-q[2],-q[1],q[3]],[mirror[0],mirror[2],mirror[1]])
        for model in models:
            mu_path=args.game_data/(model.get('model')+'.mu')
            if not mu_path.exists():
                candidates=list(path.parent.rglob(mu_path.name))
                if len(candidates)==1: mu_path=candidates[0]
                else: missing.append(str(mu_path));continue
            if mu_path not in loaded:
                mu=Mu();mu.read(str(mu_path));loaded[mu_path]=mu
            mu=loaded[mu_path]
            pos=numbers(model.get('position','0,0,0'),[0]*3);scl=numbers(model.get('scale','1,1,1'),[1]*3)
            matrix=partmat@transform([pos[0],pos[2],pos[1]],[0,0,0,1],[scl[0]*scale,scl[2]*scale,scl[1]*scale])
            def recurse(obj,matrix,first=False):
                mat=matrix@mu_transform(obj.transform,first)
                mesh=getattr(obj,'shared_mesh',None);renderer=getattr(obj,'renderer',None)
                if mesh and renderer and len(mesh.uvs)==len(mesh.verts):
                    vertex=np.c_[np.array(mesh.verts),np.ones(len(mesh.verts))]@mat.T
                    vertex=np.c_[vertex[:,0],-vertex[:,1],vertex[:,2]-10]
                    for sub,faces in enumerate(mesh.submeshes):
                        material_id=make_material(mu,renderer.materials[min(sub,len(renderer.materials)-1)],obj.transform.name,cfg,mu_path.parent,part)
                        if not faces:continue
                        face=np.array(faces);triangles.extend(vertex[face]);uvs.extend(np.array(mesh.uvs)[face]);ids.extend([material_id]*len(faces))
                for child in obj.children:recurse(child,mat)
            recurse(mu.obj,matrix,True)
    source=np.array(triangles); source_uv=np.array(uvs); source_ids=np.array(ids)
    target=np.array([[float(v) for v in line.split()[1:4]] for line in (out/'Poseidon_SSTO_Block_2.5_printable.obj').read_text().splitlines() if line.startswith('v ')])*.001
    target=target.reshape(-1,3,3)
    distances,nearest=cKDTree(source.mean(1)).query(target.mean(1))
    np.savez('/tmp/pos-replay-check/paint-source.npz',source=source,source_uv=source_uv,source_ids=source_ids,target=target,distances=distances,nearest=nearest)
    result_uv=np.zeros((len(target),3,2),dtype='<f4');result_id=np.zeros(len(target),dtype='<u2');matched=0
    for i,(distance,index) in enumerate(zip(distances,nearest)):
        if distance>.003:continue
        d=np.linalg.norm(target[i,:,None,:]-source[index,None,:,:],axis=2)
        order=d.argmin(1)
        if np.max(d.min(1))>.003 or len(set(order))!=3:continue
        result_uv[i]=source_uv[index,order];result_id[i]=source_ids[index];matched+=1
    exact=matched
    target_normals=np.cross(target[:,1]-target[:,0],target[:,2]-target[:,0]); target_normals/=np.maximum(1e-12,np.linalg.norm(target_normals,axis=1))[:,None]
    source_normals=np.cross(source[:,1]-source[:,0],source[:,2]-source[:,0]); source_normals/=np.maximum(1e-12,np.linalg.norm(source_normals,axis=1))[:,None]
    missing_indices=np.flatnonzero(result_id==0)
    candidate_distance,candidates=cKDTree(source.mean(1)).query(target[missing_indices].mean(1),k=12)
    for row,i in enumerate(missing_indices):
        alignment=np.abs(source_normals[candidates[row]]@target_normals[i])
        scores=candidate_distance[row]**2+(1-alignment)*.04
        best=int(scores.argmin()); index=int(candidates[row,best])
        if candidate_distance[row,best]>.3 or alignment[best]<.85:continue
        basis=(source[index,1:]-source[index,0]).T
        coeff=np.linalg.lstsq(basis,(target[i]-source[index,0]).T,rcond=None)[0].T
        if np.max(np.abs(coeff))>8:continue
        result_uv[i]=source_uv[index,0]+coeff@(source_uv[index,1:]-source_uv[index,0])
        result_id[i]=source_ids[index];matched+=1
    binary=result_uv.tobytes()+result_id.tobytes();(out/'replay-surfaces.bin').write_bytes(binary)
    metadata={'schema':1,'sourceTriangles':len(target),'matchedTriangles':matched,'coverage':matched/len(target),'exactTriangles':exact,'projectedTriangles':matched-exact,
              'craft':args.craft.name,'craftSha256':hashlib.sha256(args.craft.read_bytes()).hexdigest(),
              'uvBytes':result_uv.nbytes,'materials':materials,'missingParts':sorted(set(missing)),
              'notes':'Exact triangle UV recovery plus local surface projection for changed tessellation. TU color masks baked with the supplied craft palette. Unmatched triangles use a neutral material; Three.js approximates the game shader and reflections.'}
    (out/'replay-surfaces.json').write_text(json.dumps(metadata,indent=2)+'\n')
    print(json.dumps({k:metadata[k] for k in ['sourceTriangles','matchedTriangles','coverage','exactTriangles','projectedTriangles','missingParts']},indent=2));print('materials',len(materials))

if __name__=='__main__':main()
