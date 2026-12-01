'use strict';
async function appendRatingHistory(host,course){
  const section=el('section','rating-history'),title=el('h3','','이전 학기 · 다른 분반 최종평가');section.append(title,el('p','form-help','같은 학교·과목·교수의 최종평가를 학기와 분반별로 확인합니다. 일일평가와 토론 내용은 공개되지 않습니다.'));
  const status=el('p','form-help','최종평가 이력 확인 중…');section.append(status);host.append(section);
  try{
    const records=await window.NA04Api('rating_history',{course});if(!section.isConnected)return;
    if(!Array.isArray(records))throw Error('평가 이력을 확인하지 못했어요.');
    status.textContent=records.length?'열람할 학기·분반을 선택하세요.':'이 과목·교수의 등록된 최종평가가 아직 없습니다.';
    const select=el('select');select.setAttribute('aria-label','최종평가 학기와 분반');const placeholder=el('option','','학기·분반 선택');placeholder.value='';select.append(placeholder);
    records.forEach((r,i)=>{const o=r.offering,times=o.meetings.map(m=>`${days[m.day]} ${m.start}–${m.end}`).join(', ');const option=el('option','',`${o.year}년 ${terms[o.term]} · ${times||o.number||'시간 미지정'} · ${r.count}개`);option.value=String(i);select.append(option);});
    const content=el('div');select.onchange=()=>{content.replaceChildren();if(select.value==='')return;const r=records[Number(select.value)];content.append(el('strong','',`최종평점 ${r.average} / 5 · ${r.count}개`));const list=el('ul','final-comments');for(const comment of r.comments)list.append(el('li','',comment));content.append(list,el('small','','한줄평은 해당 분반의 최근 10개입니다.'));};if(records.length)section.append(select,content);
  }catch(e){status.textContent=e.message;section.append(button('다시 조회',()=>{section.remove();appendRatingHistory(host,course);}));}
}
function experienceCourse(course,t=activeTimetable()){return {school:course.school,title:course.title,professor:course.professor,offering:DiscussionModel.offering({...data,activeTimetableId:t.id},course)};}
const lessonDialog=el('dialog','wide-dialog');lessonDialog.id='lesson-settings-dialog';document.body.append(lessonDialog);
async function openLessonSettings(course){
  const t=activeTimetable(),c=experienceCourse(course,t);headingDialog(lessonDialog,`${course.title} · 실제 수업 일정`,'내가 확인한 일정입니다. 공식 수강 정보나 다른 학생의 시간표를 변경하지 않습니다.');
  const status=el('p','form-help','일정을 불러오는 중…');lessonDialog.append(status);lessonDialog.showModal();
  try{
    const result=await window.NA04Api('lesson_get',{course:c});if(!lessonDialog.open||!status.isConnected)return;
    const form=el('form');form.innerHTML='<label>휴강일 (한 줄에 YYYY-MM-DD)<textarea name="cancelled" rows="3" placeholder="2026-12-08"></textarea></label><label>보강일과 시간 (한 줄에 YYYY-MM-DD HH:MM HH:MM)<textarea name="makeups" rows="3" placeholder="2026-12-09 09:00 11:00"></textarea></label><label>실제 종강일 (선택)<input type="date" name="lastDate"></label><p class="form-help">종강일을 비우면 정규 수업에서 휴강을 제외하고 보강을 포함해 마지막 수업일을 계산합니다. 종강일 이후 수업은 오늘의 강의 우선 표시에서 제외합니다. 주차 번호는 개강일 기준을 유지합니다.</p><button type="submit" class="primary full">내 수업 일정 저장</button>';
    const fields=form.elements,s=result.settings;fields.cancelled.value=s.cancelled.join('\n');fields.makeups.value=s.makeups.map(m=>`${m.date} ${m.start} ${m.end}`).join('\n');fields.lastDate.value=s.lastDate||'';fields.lastDate.min=result.startsOn;fields.lastDate.max=result.endsOn;
    status.textContent=`학기 ${result.startsOn} ~ ${result.endsOn} · 마지막 수업일 ${result.lastDate||'미정'}`;
    form.onsubmit=async e=>{e.preventDefault();const split=v=>v.split(/\r?\n/).map(s=>s.trim()).filter(Boolean);const cancelled=split(fields.cancelled.value),makeups=split(fields.makeups.value).map(line=>{const [date,start,end,...extra]=line.split(/\s+/);return {date,start,end,extra};});const lastDate=fields.lastDate.value;
      const validDate=d=>AcademicWeek.day(d)!==null&&d>=result.startsOn&&d<=result.endsOn;
      if(cancelled.length>40||makeups.length>40||cancelled.some(d=>!validDate(d))||makeups.some(m=>!validDate(m.date)||m.extra.length||!/^([01]\d|2[0-3]):[0-5]\d$/.test(m.start)||!/^([01]\d|2[0-3]):[0-5]\d$/.test(m.end)||m.start>=m.end)||(lastDate&&!validDate(lastDate))){status.textContent='학기 안의 날짜와 HH:MM 시간을 확인해주세요. 휴강·보강은 각각 40개까지 입력할 수 있어요.';return;}
      const settings={cancelled:[...new Set(cancelled)],makeups:makeups.map(({date,start,end})=>({date,start,end})),lastDate};
      if(lastDate&&settings.makeups.some(m=>m.date>lastDate)){status.textContent='보강일보다 이른 종강일을 입력할 수 없습니다.';return;}
      const submit=form.querySelector('button[type=submit]');submit.disabled=true;
      try{await window.NA04Api('lesson_save',{course:c,settings});const saved=save({...data,lessonSettings:{...data.lessonSettings,[`${t.id}:${course.id}`]:settings}});if(saved){lessonDialog.close();render();notify('실제 수업 일정과 최종평가 시작일을 반영했어요.');}else status.textContent='서버에는 저장됐지만 이 브라우저에는 저장하지 못했습니다. 저장 공간을 확인해주세요.';}catch(error){status.textContent=error.message;}finally{submit.disabled=false;}
    };lessonDialog.append(form);
  }catch(e){status.textContent=e.message;}
}
const detailBeforeExperience=openDetail;openDetail=function(id){detailBeforeExperience(id);const c=data.courses.find(c=>c.id===id);if(c){const action=button('휴강·보강·종강일 설정',()=>{detail.close();openLessonSettings(c);});detail.querySelector('.actions').append(action);}};

const reviewBeforeDelete=reviewCard;reviewCard=function(r,c,entry=null){const card=reviewBeforeDelete(r,c,entry);if(entry)return card;const actions=card.querySelector('.actions');actions.append(el('span','form-help',r.publicPending?'공개 게시 대기':r.publicId?'서버에 공개됨':'개인 저장'));
  actions.append(button('내 평가 삭제',async()=>{
    if(!confirm('이 평가의 개인 사본과 공개 기록을 삭제할까요? 삭제 후 복구할 수 없으며 해당 분반 열람 자격이 사라질 수 있습니다. 대화는 별도로 관리합니다.'))return;
    try{if(r.publicClientId)await window.NA04Api('delete_review',{clientId:r.publicClientId});if(save({...data,reviews:data.reviews.filter(v=>v!==r)})){detail.close();render();await loadShared();notify('평가를 삭제했어요.');}}catch(e){notify('삭제하지 못했어요. '+e.message);}
  }));return card;
};
const postsDialog=el('dialog','wide-dialog');postsDialog.id='my-posts-dialog';document.body.append(postsDialog);
async function openMyPosts(offset=0){
  headingDialog(postsDialog,'내 공개 대화·최종평가','이 브라우저의 익명 계정으로 작성한 글입니다. 일일평가는 내 평가 목록에서 삭제하세요.');const status=el('p','form-help','불러오는 중…');postsDialog.append(status);if(!postsDialog.open)postsDialog.showModal();
  try{const result=await window.NA04Api('my_posts',{offset});if(!status.isConnected)return;status.textContent='글을 삭제하면 복구할 수 없습니다. 최종평가 삭제는 공개 평균에도 반영됩니다.';
    for(const [key,title,action] of [['finals','최종평가','delete_final'],['messages','익명 대화','delete_message']]){postsDialog.append(el('h3','',title));if(!result[key].length)postsDialog.append(el('p','','이 페이지에 작성한 글이 없습니다.'));
      for(const post of result[key]){const row=el('article','history-card');row.append(el('p','',key==='finals'?`${post.payload.course.title} · ${post.payload.course.offering.year}년 · ${post.payload.review.overall} / 5 · ${post.payload.review.comment}`:post.body));row.append(button('이 글 삭제',async()=>{if(!confirm('이 글을 영구 삭제할까요?'))return;try{await window.NA04Api(action,{id:post.id});await openMyPosts(offset);await loadShared();}catch(e){notify(e.message);}}));postsDialog.append(row);}}
    const nav=el('div','actions'),prev=button('이전 글',()=>openMyPosts(Math.max(0,offset-100))),next=button('다음 글',()=>openMyPosts(offset+100));prev.disabled=offset===0;next.disabled=result.finals.length<100&&result.messages.length<100;nav.append(prev,next);postsDialog.append(nav);
  }catch(e){status.textContent=e.message;}
}
minePanel.prepend(button('내 공개 대화·최종평가 관리',()=>openMyPosts()));
minePanel.prepend(el('p','form-help','익명 계정별 시간당 한도: 일일평가 30회 · 최종평가 10회 · 대화 120회. 수정도 포함되며 삭제해도 한도가 초기화되지 않습니다. 실제 수강생 인증을 의미하지 않습니다.'));
render();
