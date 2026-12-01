'use strict';
const finalDialog=el('dialog','wide-dialog');finalDialog.id='final-review-dialog';document.body.append(finalDialog);
function appendFinalReviewAction(card,course,all){
  const t=all?activeTimetable():evaluationTimetable();if(!t)return;
  const action=button('학기말 최종평가',()=>openFinalReview(course,t),'secondary final-review-button');
  const current=currentEvaluationTerm();
  const period=AcademicWeek.matchesTerm(t,current)?current:AcademicWeek.terms.find(p=>AcademicWeek.matchesTerm(t,p));
  const state={...data,activeTimetableId:t.id},settings=CourseExperience.settings(state,course.id);
  const last=CourseExperience.lastDate(DiscussionModel.offering(state,course),period,settings);
  const today=evaluationToday();
  action.disabled=!AcademicWeek.matchesTerm(t,current)||!CourseExperience.finalReviewAvailable(last,period,today);
  const availability=last?`${settings.lastDate||settings.cancelled.length||settings.makeups.length?'내가 설정한 일정 · ':''}${last} ~ ${period.endsOn}`:'수업 일정 확인 후 최종평가 가능';
  const reason=!last?'수업 일정 확인 필요':today<last?'최종평가 시작 전':today>period.endsOn?'최종평가 종료':'최종평가 기간';
  card.append(el('p','final-availability',`${reason} · ${availability}`),action);
  action.title=`${reason} · ${availability}`;
  const daily=card.querySelector('.card-bottom button');
  if(!daily.disabled)daily.textContent=daily.textContent.includes('수정')?'일일 평가 수정':'일일 평가하기';
  daily.className='secondary daily-review-button';
}
async function openFinalReview(course,timetable){
  const state={...data,activeTimetableId:timetable.id};
  const publicCourse={school:course.school,title:course.title,professor:course.professor,offering:DiscussionModel.offering(state,course)};
  if(!window.NA04FinalReview){notify('서버 연결 후 최종평가를 작성할 수 있어요.');return;}
  let result;
  try{result=await window.NA04FinalReview('final_status',{course:publicCourse});}catch(error){notify(error.message);return;}
  if(!result.canSubmit){notify('최종평가는 마지막 수업일부터 학기 종료일까지 작성할 수 있어요.');return;}
  if(finalDialog.open)return;
  headingDialog(finalDialog,`${course.title} · 최종평가`,`${timetableLabel(timetable)} · ${course.professor} 교수님`);
  const notice=el('div','chat-warning');notice.append(el('strong','','한 학기 전체에 대한 최종평가입니다.'),el('p','','마지막 주차의 일일 평가와 별도로 저장됩니다. 이 최종평가의 평점과 한줄평은 이 수업을 수강하려는 학생 누구나 수업 추가 화면에서 확인할 수 있습니다. 한 학기 전체의 수업 경험을 바탕으로 최대한 객관적인 시선으로 평가해주세요. 구체적인 근거를 적고 개인정보나 인신공격은 피해주세요.'));
  const status=el('p','form-help','마지막 수업일과 최종평가 작성 기간을 확인하는 중…');status.setAttribute('role','status');finalDialog.append(notice,status);finalDialog.showModal();
  try{
    status.textContent=result.lastDate?`마지막 수업일 ${result.lastDate} · 작성·수정 기간 ${result.lastDate} ~ ${result.endsOn}`:'수업 시간이 없어 마지막 수업일을 계산할 수 없습니다. 내 시간표에서 시간을 등록해주세요.';
    finalDialog.append(el('p','form-help','정규 시간표와 내가 설정한 휴강·보강·종강일로 계산합니다. 과목 상세에서 실제 수업 일정을 설정할 수 있으며 공식 일정과 확인해주세요.'));
    const form=el('form');
    for(const [key,title] of metrics){const field=el('fieldset','rating-row');field.append(el('legend','',title));const options=el('div','rating-options');for(let n=1;n<=5;n++){const label=el('label'),input=el('input');input.type='radio';input.name=key;input.value=n;input.required=true;input.setAttribute('aria-label',`${title} ${n}점`);input.checked=result.review?.[key]===n;label.append(input,el('span','',String(n)));options.append(label);}field.append(options);form.append(field);}
    const label=el('label','','한 학기를 돌아보는 한줄평'),comment=el('textarea');comment.name='comment';comment.required=true;comment.maxLength=500;comment.rows=3;comment.placeholder='수업의 장점과 개선점을 구체적이고 객관적으로 적어주세요.';comment.value=result.review?.comment||'';label.append(comment);form.append(label);
    const consent=el('label','final-consent'),checkbox=el('input');checkbox.type='checkbox';checkbox.required=true;consent.append(checkbox,document.createTextNode('평점과 한줄평이 수강을 고려하는 모든 학생에게 공개됨을 확인했습니다.'));form.append(consent);
    const submit=el('button','primary full',result.review?'최종평가 수정 및 공개':'최종평가 저장 및 공개');submit.type='submit';form.append(submit);
    form.onsubmit=async e=>{e.preventDefault();if(!form.reportValidity())return;const fields=new FormData(form);const review={date:result.lastDate,session:'최종평가',weekStart:AcademicWeek.start(timetable),comment:comment.value.trim()};if(!review.comment){comment.setCustomValidity('한줄평을 입력해주세요.');comment.reportValidity();return;}for(const [key] of metrics)review[key]=Number(fields.get(key));submit.disabled=true;try{await window.NA04FinalReview('final_review',{course:publicCourse,review,noticeAccepted:checkbox.checked});finalDialog.close();notify('최종평가가 저장됐어요. 수업 추가 화면에서 누구나 확인할 수 있습니다.');}catch(error){status.textContent=error.message;submit.disabled=false;}};
    comment.oninput=()=>comment.setCustomValidity('');finalDialog.append(form);
  }catch(error){if(status.isConnected)status.textContent=error.message;}
}
render();
