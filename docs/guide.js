(function(){
 var still=matchMedia('(prefers-reduced-motion: reduce)');
 function paper(f){return [].slice.call(f.querySelectorAll('.mv')).filter(function(e){return e.getClientRects().length&&e.getBoundingClientRect().width})[0]}
 function show(next){
  var now=next.parentNode.querySelector('.state.on');if(now===next)return;
  var a=paper(now),from=a&&a.getBoundingClientRect();
  now.classList.remove('on');next.classList.add('on');
  var b=paper(next);if(!from||!b||still.matches||!b.animate)return;
  var to=b.getBoundingClientRect(),k=b.ownerSVGElement.getBoundingClientRect().width/b.ownerSVGElement.viewBox.baseVal.width;
  var x=((from.left+from.width/2)-(to.left+to.width/2))/k,y=((from.top+from.height/2)-(to.top+to.height/2))/k;
  b.animate([{transform:'translate('+x+'px,'+y+'px)'},{transform:'translate('+x/2+'px,'+(y/2-24)+'px)'},{transform:'none'}],{duration:650,easing:'cubic-bezier(.5,0,.2,1)'});
 }
 document.querySelectorAll('[data-show]').forEach(function(b){b.addEventListener('click',function(){
  b.parentNode.querySelectorAll('button').forEach(function(o){o.setAttribute('aria-pressed',o===b)});
  show(document.getElementById(b.dataset.show));
 })});
 document.querySelectorAll('.step').forEach(function(g){
  var list=[].slice.call(g.closest('section').querySelectorAll('.state')),at=0,btn=g.querySelectorAll('button'),count=g.querySelector('.count');
  function draw(){btn[0].disabled=at===0;btn[1].disabled=at===list.length-1;count.textContent='Step '+(at+1)+' of '+list.length}
  btn.forEach(function(b){b.addEventListener('click',function(){at=Math.max(0,Math.min(list.length-1,at+ +b.dataset.step));show(list[at]);draw();if(b.disabled)btn[at===0?1:0].focus()})});draw();
 });
 document.querySelectorAll('.state figcaption').forEach(function(c){c.setAttribute('aria-live','polite')});
 addEventListener('beforeprint',function(){document.querySelectorAll('details').forEach(function(d){d.open=true})});
})();

(function(){
  var room=document.getElementById('update'); if(!room) return;
  var before=room.querySelector('[data-show="u0"]'), after=room.querySelector('[data-show="u1"]');
  function label(){ after.textContent=after.getAttribute('aria-pressed')==='true'?'After update':'Run update'; }
  before.addEventListener('click',function(){ setTimeout(label,0); });
  after.addEventListener('click',function(){ setTimeout(label,0); });
  document.getElementById('edit-again').addEventListener('click',function(){
    before.click(); before.focus({preventScroll:true});
    var reduce=window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    room.scrollIntoView({behavior:reduce?'auto':'smooth',block:'start'});
  });
})();
