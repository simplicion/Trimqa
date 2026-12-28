import { Router } from 'express';
import * as contentCalendarController from './content-calendar.controller';

const router = Router();

router.post('/create', contentCalendarController.createCalendar);
router.get('/project/:projectId/slots', contentCalendarController.getProjectCalendarSlots);
router.post('/project/:projectId/assign', contentCalendarController.assignProjectPieces);
router.get('/', contentCalendarController.listCalendars);
router.get('/:id', contentCalendarController.getCalendar);
router.put('/:id', contentCalendarController.updateCalendar);
router.delete('/:id', contentCalendarController.deleteCalendar);

router.get('/:id/pieces', contentCalendarController.getCalendarPieces);
router.post('/:id/pieces', contentCalendarController.createCalendarPiece);
router.post('/:id/pieces/bulk-delete', contentCalendarController.bulkDeleteCalendarPieces);
router.put('/:id/pieces/:pieceId', contentCalendarController.updateCalendarPiece);
router.delete('/:id/pieces/:pieceId', contentCalendarController.deleteCalendarPiece);

export default router;
