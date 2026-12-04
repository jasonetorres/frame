#include <cstdint>
#include <iostream>
#include <string>
#include <vector>
#include <algorithm>
#include "uvc_camera.h"
int main(int argc,char** argv) {
 if(argc<2) return 2;
 try {
 std::vector<uvc::UVCCameraInfo> devices; uvc::GetUVCCameraList(devices);
 std::vector<uvc::UVCCameraInfo> matches;
 for(auto &d:devices) if(d.friendly_name.find("Link 2C")!=std::string::npos || d.display_name.find("Link 2C")!=std::string::npos) matches.push_back(d);
 if(matches.size()!=1) { std::cerr<<"Connect exactly one Link 2C"; return 3; }
 uvc::UVCCameraController c(matches[0]); uvc::UVCCameraExtendController e(matches[0]);
 std::string cmd=argv[1]; bool ok=false;
 if(cmd=="read") {
 uint16_t iso=0,wb=0; long shutter=0,focus=0; bool ae=false,af=false; uint8_t awb=0;
 if(e.GetISOValue(iso)) std::cout<<"iso="<<iso<<"\n";
 if(c.GetShutterSpeed(shutter)) std::cout<<"shutter="<<shutter<<"\n";
 if(e.GetAutoExposureStatus(ae)) std::cout<<"ae="<<ae<<"\n";
 if(c.GetWhitebalanceTemperatureValue(wb)) std::cout<<"wb="<<wb<<"\n";
 if(c.GetWhitebalanceTemperatureMode(awb)) std::cout<<"awb="<<int(awb)<<"\n";
 if(c.GetAutoFocusStatus(af)) std::cout<<"af="<<af<<"\n";
 if(c.GetFocusAbsolute(focus)) std::cout<<"focus="<<focus<<"\n";
 uvc::CameraControlInfo range{}; if(c.GetFocusAbsoluteRange(range)) std::cout<<"focusMin="<<range.min<<"\nfocusMax="<<range.max<<"\nfocusStep="<<range.step<<"\n";
 if(c.GetWhitebalanceTemperatureRange(range)) std::cout<<"wbMin="<<range.min<<"\nwbMax="<<range.max<<"\nwbStep="<<range.step<<"\n";
 std::vector<long> speeds; if(c.GetShutterSpeedList(speeds)) {std::cout<<"speeds=";for(auto v:speeds) std::cout<<v<<",";std::cout<<"\n";}
 std::map<uvc::ExtendFuction,bool> flags; if(e.GetExtendFuncStatus(flags)&&flags.count(uvc::ExtendFuction::HDR)) std::cout<<"hdr="<<flags[uvc::ExtendFuction::HDR]<<"\n";
 return 0;
 }
 if(argc!=3) return 2; long v=std::stol(argv[2]);
 if(cmd=="iso" && v>=100 && v<=3200) ok=e.SetISOValue(uint16_t(v));
 else if(cmd=="shutter") {std::vector<long> speeds; if(c.GetShutterSpeedList(speeds)&&std::find(speeds.begin(),speeds.end(),v)!=speeds.end()) ok=c.SetShutterSpeed(v);}
 else if(cmd=="ae") ok=e.EnableAutoExposure(v!=0);
 else if(cmd=="af") ok=c.EnableAutoFocus(v!=0);
 else if(cmd=="awb") ok=c.SetWhitebalanceTemperatureMode(v!=0);
 else if(cmd=="wb" || cmd=="focus") {uvc::CameraControlInfo r{};bool supported=cmd=="wb"?c.GetWhitebalanceTemperatureRange(r):c.GetFocusAbsoluteRange(r);if(supported&&v>=r.min&&v<=r.max&&(r.step<=0||(v-r.min)%r.step==0)) ok=cmd=="wb"?c.SetWhitebalanceTemperatureValue(uint16_t(v)):c.SetFocusAbsolute(v);}
 else if(cmd=="hdr") ok=e.EnableExtendFuncWork(uvc::ExtendFuction::HDR,v!=0);
 if(!ok) {std::cerr<<"Camera rejected "<<cmd;return 4;} return 0;
 } catch(...) {std::cerr<<"SDK operation failed";return 5;}
}
