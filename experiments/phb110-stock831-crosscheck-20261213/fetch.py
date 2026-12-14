from pathlib import Path
import json,urllib.request,concurrent.futures as futures,hashlib,time
repos=[["denialwm/linux-perpetua","f2941a66b02ad4e71ca2b219368bac57c8bf8c50"],["torvalds/linux","c03c1a14507dfaf8b856c2608f9ac216021fc222"],["degdag/sm8550-mainline","ebc3c66e586688fc43c2e3f025a325faa8b91a7b"],["OnePlusOSS/android_kernel_oneplus_sm8550","71aa060ec9aa99352406edf9298099367b56b864"],["OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550","57664e711cd1e284f91fe907feb45db790d8e452"]]
files=[["drivers/gpu/drm/msm/msm_mdss.c","arch/arm64/boot/dts/qcom/sm8550.dtsi","drivers/interconnect/qcom/sm8550.c","drivers/interconnect/qcom/bcm-voter.c","drivers/soc/qcom/rpmh-rsc.c","drivers/soc/qcom/rpmh.c","drivers/interconnect/core.c","drivers/interconnect/qcom/icc-rpmh.c","drivers/media/platform/qcom/iris/iris_vpu_common.c","drivers/pmdomain/qcom/rpmhpd.c","drivers/gpu/drm/msm/disp/dpu1/dpu_kms.c","drivers/media/platform/qcom/iris/iris_resources.c","drivers/media/platform/qcom/iris/iris_probe.c","Makefile"],["drivers/gpu/drm/msm/msm_mdss.c","arch/arm64/boot/dts/qcom/sm8550.dtsi","drivers/interconnect/qcom/sm8550.c","drivers/interconnect/qcom/bcm-voter.c","drivers/soc/qcom/rpmh-rsc.c","drivers/soc/qcom/rpmh.c","drivers/interconnect/core.c","drivers/interconnect/qcom/icc-rpmh.c","drivers/media/platform/qcom/iris/iris_vpu_common.c","drivers/pmdomain/qcom/rpmhpd.c","drivers/gpu/drm/msm/disp/dpu1/dpu_kms.c","drivers/media/platform/qcom/iris/iris_resources.c","drivers/media/platform/qcom/iris/iris_probe.c","Makefile"],["drivers/gpu/drm/msm/msm_mdss.c","arch/arm64/boot/dts/qcom/sm8550.dtsi","drivers/interconnect/qcom/sm8550.c","drivers/interconnect/qcom/bcm-voter.c","drivers/soc/qcom/rpmh-rsc.c","drivers/soc/qcom/rpmh.c","drivers/interconnect/core.c","drivers/interconnect/qcom/icc-rpmh.c","drivers/media/platform/qcom/iris/iris_vpu_common.c","drivers/pmdomain/qcom/rpmhpd.c","drivers/gpu/drm/msm/disp/dpu1/dpu_kms.c","drivers/media/platform/qcom/iris/iris_resources.c","drivers/media/platform/qcom/iris/iris_probe.c","Makefile","arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts","arch/arm64/boot/dts/qcom/sm8550-oneplus-salami_12G.dts","arch/arm64/configs/sm8550.config"],["drivers/interconnect/qcom/kalama.c","drivers/interconnect/qcom/bcm-voter.c","drivers/interconnect/qcom/icc-rpmh.c","drivers/interconnect/core.c","drivers/soc/qcom/rpmh.c","drivers/soc/qcom/rpmh-rsc.c","Makefile"],["vendor/qcom/opensource/display-drivers/msm/msm_drv.c","vendor/qcom/opensource/display-drivers/msm/sde_power_handle.c","vendor/qcom/opensource/display-drivers/msm/sde_power_handle.h","vendor/qcom/opensource/display-drivers/msm/sde_rsc.c","vendor/qcom/opensource/display-drivers/msm/sde/sde_core_perf.c","vendor/qcom/opensource/display-drivers/msm/sde/sde_kms.c","vendor/qcom/opensource/display-drivers/msm/sde/sde_encoder.c","vendor/qcom/opensource/display-drivers/msm/sde_rsc_hw_v3.c","vendor/qcom/proprietary/display-devicetree/display/kalama-sde.dtsi","kernel_platform/qcom/proprietary/devicetree/qcom/kalama.dtsi","vendor/qcom/opensource/video-driver/driver/variant/iris3/src/msm_vidc_iris3.c","vendor/qcom/opensource/video-driver/driver/vidc/src/venus_hfi.c","vendor/qcom/opensource/display-drivers/config/gki_kalamadispconf.h"]]
files[2].remove("arch/arm64/boot/dts/qcom/sm8550-oneplus-salami_12G.dts")
files[2].append("arch/arm64/boot/dts/qcom/Makefile")
for i in [0,3]:
 files[i].extend(['include/soc/qcom/tcs.h','include/dt-bindings/interconnect/qcom,icc.h','drivers/interconnect/qcom/icc-rpmh.h'])
labels=['qing-base','ynk-base','degdag','op-kernel','op-modules']
def fetch(pair):
 i,path=pair
 repo,ref=repos[i]
 out=Path(labels[i])/path
 out.parent.mkdir(parents=True,exist_ok=True)
 url=f'https://raw.githubusercontent.com/{repo}/{ref}/{path}'
 for j in range(3):
  try:
   data=out.read_bytes() if out.exists() else urllib.request.urlopen(url,timeout=14).read()
   if len(data)<40 or data.startswith(b'<!DOCTYPE'): raise ValueError('Unexpected response')
   if not out.exists(): out.write_bytes(data)
   git_oid=hashlib.sha1(b'blob %d\0'%len(data)+data).hexdigest()
   return (str(out.as_posix()),git_oid,hashlib.sha256(data).hexdigest(),url)
  except Exception as e:
   if j==2 or '404' in str(e):print('error',out,e,flush=True);return
   time.sleep(1)
with futures.ThreadPoolExecutor(max_workers=7) as pool:
 r=[x for x in pool.map(fetch,[(i,p) for i,arr in enumerate(files) for p in arr]) if x]
Path('sources.tsv').write_text('path\tgit_blob\tsha256\turl\n'+''.join('\t'.join(row)+'\n' for row in r),encoding='utf-8')
print('verified files',len(r),'out of',sum(map(len,files)))
