(() => {
  const key=new URLSearchParams(location.search).get('bolum');
  const allowed=['listing-checks','listings','directory','users','reports','activity','usage','design','jobs'];
  if(!allowed.includes(key))return;
  const dashboard=document.querySelector('#dashboard');
  if(!dashboard)return;
  function open(){
    const tab=dashboard.querySelector('[data-tab="'+key+'"]');
    if(dashboard.hidden||!tab)return false;
    requestAnimationFrame(()=>tab.click());
    return true;
  }
  if(open())return;
  const observer=new MutationObserver(()=>{if(open())observer.disconnect();});
  observer.observe(dashboard,{attributes:true,attributeFilter:['hidden'],childList:true,subtree:true});
})();
